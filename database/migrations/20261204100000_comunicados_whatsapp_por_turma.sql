-- Incremento posterior à trilha de journal de notificações.
begin;

create table magika_private.modelos_comunicado_turma (
  codigo text primary key,
  mensagem text not null check (length(btrim(mensagem)) between 1 and 4096)
);
alter table magika_private.modelos_comunicado_turma enable row level security;
revoke all on magika_private.modelos_comunicado_turma from public, anon, authenticated, service_role;
insert into magika_private.modelos_comunicado_turma values ('homologacao_f07b', $texto$Magika CRM — Comunicado de homologação

Esta mensagem confirma o funcionamento do envio automatizado de comunicados aos grupos vinculados às turmas.

Mensagem de teste operacional.$texto$);

alter table public.notificacoes
  alter column aluno_id drop not null,
  add column destinatario_tipo text not null default 'INDIVIDUAL',
  add column turma_destinataria_id uuid references public.turmas(id),
  add column modelo_comunicado text references magika_private.modelos_comunicado_turma(codigo),
  add column solicitado_por uuid references auth.users(id),
  add column destino_grupo_jid text,
  drop constraint notificacoes_tipo_check,
  add constraint notificacoes_tipo_check check (tipo in ('acesso_proximo_vencimento','acesso_vencido',
    'renovacao_confirmada','remocao_pendente','mensagem_manual','comunicado_turma')),
  add constraint notificacoes_destinatario_coerente check (
    (destinatario_tipo='INDIVIDUAL' and aluno_id is not null and tipo<>'comunicado_turma'
      and turma_destinataria_id is null and modelo_comunicado is null and destino_grupo_jid is null)
    or
    (destinatario_tipo='GRUPO' and aluno_id is null and periodo_acesso_id is null
      and canal='whatsapp' and tipo='comunicado_turma' and turma_destinataria_id is not null
      and grupo_id is not null and modelo_comunicado is not null and solicitado_por is not null
      and execucao_integracao_id is null and dados='{}'::jsonb and mensagem is not null
      and (destino_grupo_jid is null or destino_grupo_jid ~ '^[0-9]+(-[0-9]+)?@g[.]us$'))
  );

create function magika_private.destino_comunicado_turma(p_turma uuid, p_grupo uuid default null)
returns table(grupo_id uuid,jid text) language sql volatile set search_path='' as $$
  select g.id,g.whatsapp_group_id
  from public.turmas_grupos_whatsapp tg
  join public.grupos_whatsapp g on g.id=tg.grupo_whatsapp_id
  join public.turmas t on t.id=tg.turma_id
  where t.id=p_turma and t.execucao_integracao_id is null and tg.execucao_integracao_id is null
    and g.execucao_integracao_id is null and tg.ativo and g.ativo and g.autorizado
    and g.disponivel_no_whatsapp and g.modo_operacao='operacao_controlada'
    and g.whatsapp_group_id ~ '^[0-9]+(-[0-9]+)?@g[.]us$'
    and (p_grupo is null or g.id=p_grupo)
  for share of t,tg,g
$$;

create function public.enfileirar_comunicado_turma(p_turma_id uuid,p_modelo text,p_pedido uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare vinculo record; n public.notificacoes%rowtype; corpo text; ator uuid := auth.uid();
  claims jsonb := coalesce(nullif(current_setting('request.jwt.claims',true),'')::jsonb,'{}'::jsonb);
  chave text;
begin
  if ator is null or claims->>'role' is distinct from 'authenticated'
    or coalesce(claims->>'session_id','') !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
    or coalesce(claims->>'exp','') !~ '^[0-9]{1,12}$'
    or magika_private.perfil() is distinct from 'administrador'
  then raise exception 'Comunicado de turma não autorizado.' using errcode='42501'; end if;
  if to_timestamp((claims->>'exp')::double precision)<=clock_timestamp() then
    raise exception 'Sessão administrativa expirada.' using errcode='42501';
  end if;
  perform 1 from auth.sessions s where s.id=(claims->>'session_id')::uuid and s.user_id=ator
    and (s.not_after is null or s.not_after>clock_timestamp()) for share;
  if not found then raise exception 'Sessão administrativa inativa.' using errcode='42501'; end if;
  perform 1 from magika_private.usuarios_perfis where usuario_id=ator and perfil='administrador' and ativo for share;
  if not found then raise exception 'Perfil administrativo inativo.' using errcode='42501'; end if;
  if p_pedido is null then raise exception 'Identificador do pedido obrigatório.' using errcode='22023'; end if;
  chave := 'comunicado_turma:' || p_pedido;
  perform pg_advisory_xact_lock(hashtextextended(chave,0));
  select * into n from public.notificacoes where chave_evento=chave;
  if found then
    if (n.turma_destinataria_id,n.modelo_comunicado,n.solicitado_por) is distinct from (p_turma_id,p_modelo,ator) then
      raise exception 'Pedido de comunicado incompatível.' using errcode='22023';
    end if;
    return n.id;
  end if;
  select mensagem into corpo from magika_private.modelos_comunicado_turma where codigo=p_modelo;
  if not found then raise exception 'Modelo coletivo não aprovado.' using errcode='22023'; end if;
  select * into vinculo from magika_private.destino_comunicado_turma(p_turma_id);
  if not found then raise exception 'Turma sem grupo WhatsApp autorizado.' using errcode='22023'; end if;
  insert into public.notificacoes(tipo,canal,chave_evento,mensagem,destinatario_tipo,turma_destinataria_id,
    grupo_id,modelo_comunicado,solicitado_por)
  values('comunicado_turma','whatsapp',chave,corpo,'GRUPO',p_turma_id,vinculo.grupo_id,p_modelo,ator)
  returning id into n.id;
  return n.id;
end $$;

create function magika_private.proteger_comunicado_turma()
returns trigger language plpgsql security definer set search_path='' as $$
declare destino text;
begin
  if tg_op='UPDATE' then
    if old.destinatario_tipo is distinct from new.destinatario_tipo
      or (old.destinatario_tipo='GRUPO' and
        (old.turma_destinataria_id,old.grupo_id,old.modelo_comunicado,old.mensagem,old.solicitado_por,old.chave_evento)
        is distinct from
        (new.turma_destinataria_id,new.grupo_id,new.modelo_comunicado,new.mensagem,new.solicitado_por,new.chave_evento))
    then raise exception 'Destinatário e conteúdo coletivo são imutáveis.' using errcode='22023'; end if;
  end if;
  if new.destinatario_tipo <> 'GRUPO' then return new; end if;
  if not exists(select 1 from magika_private.modelos_comunicado_turma m
      where m.codigo=new.modelo_comunicado and m.mensagem=new.mensagem) then
    raise exception 'Conteúdo coletivo fora do modelo aprovado.' using errcode='22023';
  end if;
  if tg_op='INSERT' then
    if new.destino_grupo_jid is not null or new.envio_iniciado_em is not null then
      raise exception 'Destino coletivo só pode ser registrado na reserva.' using errcode='22023';
    end if;
  elsif old.envio_iniciado_em is null and new.envio_iniciado_em is not null then
    select jid into destino from magika_private.destino_comunicado_turma(new.turma_destinataria_id,new.grupo_id);
    if destino is null then raise exception 'Vínculo coletivo indisponível.' using errcode='22023'; end if;
    new.destino_grupo_jid := destino;
  elsif new.destino_grupo_jid is distinct from old.destino_grupo_jid then
    raise exception 'Destino reservado é imutável.' using errcode='22023';
  end if;
  return new;
end $$;
create trigger proteger_comunicado_turma before insert or update on public.notificacoes
for each row execute function magika_private.proteger_comunicado_turma();

create function public.consultar_destino_comunicado(p_notificacao_id uuid,p_worker_id uuid,p_lease_token uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare destino jsonb;
begin
  perform magika_private.limite_worker_vinculado(p_worker_id,'notificacao');
  select jsonb_build_object('tipo','GRUPO','jid',v.jid) into destino
  from public.notificacoes n cross join lateral magika_private.destino_comunicado_turma(n.turma_destinataria_id,n.grupo_id) v
  where n.id=p_notificacao_id and n.destinatario_tipo='GRUPO' and n.status='processando'
    and n.worker_id=p_worker_id and n.lease_token=p_lease_token
    and n.lease_expires_at>clock_timestamp() and n.envio_iniciado_em is null;
  return destino;
end $$;

CREATE FUNCTION integracao_privada.reivindicar_notificacoes_destino(p_limite integer, p_worker_id uuid, p_lease_segundos integer, p_execucao_id uuid, p_identidade uuid, p_alvo_grupo uuid)
 RETURNS TABLE(notificacao_id uuid, aluno_id uuid, aluno_nome text, telefone text, grupo_id uuid, grupo_nome text, tipo text, mensagem text, tentativas integer, worker_id uuid, lease_token uuid, lease_expires_at timestamp with time zone)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare aviso public.notificacoes%ROWTYPE; motivo text;
begin
  if p_limite is null or p_limite < 1 or p_limite > 100 then
    raise exception 'O limite deve ser de 1 a 100.';
  end if;
  if p_worker_id is null then raise exception 'p_worker_id e obrigatorio.'; end if;
  if p_lease_segundos is null or p_lease_segundos < 60 or p_lease_segundos > 3600 then
    raise exception 'Lease deve ser de 60 a 3600 segundos.';
  end if;

  update public.notificacoes n
     set status = case when n.envio_iniciado_em is null then 'falha' else 'resultado_indeterminado' end,
         ultimo_erro = case
           when n.envio_iniciado_em is null then 'Lease expirado antes do inicio do envio; liberada para nova tentativa.'
           else 'Lease expirado apos inicio do envio; verificar no WhatsApp antes de reenviar.'
         end,
         agendada_para = case when n.envio_iniciado_em is null
           then pg_catalog.now() + interval '60 seconds' else n.agendada_para end,
         worker_id = null, lease_token = null, lease_expires_at = null,
         updated_at = pg_catalog.now()
   where n.execucao_integracao_id is not distinct from p_execucao_id and n.status = 'processando'
     and (p_alvo_grupo is null or n.id=p_alvo_grupo)
     and ((n.lease_expires_at is not null and n.lease_expires_at <= pg_catalog.now())
       or (n.lease_expires_at is null and n.updated_at < pg_catalog.now() - interval '15 minutes'));

  IF p_execucao_id IS NULL THEN
    FOR aviso IN SELECT n.* FROM public.notificacoes n
      WHERE n.execucao_integracao_id IS NULL AND n.status IN ('pendente','falha')
        AND (p_alvo_grupo IS NULL OR n.id=p_alvo_grupo)
        AND n.envio_iniciado_em IS NULL AND n.canal='whatsapp' AND n.agendada_para<=clock_timestamp()
        AND magika_private.motivo_obsolescencia_notificacao(n) IS NOT NULL
      ORDER BY n.agendada_para,n.id LIMIT p_limite FOR UPDATE SKIP LOCKED
    LOOP
      motivo:=magika_private.motivo_obsolescencia_notificacao(aviso);
      IF motivo IS NOT NULL THEN PERFORM magika_private.cancelar_notificacao_obsoleta(aviso,motivo,'reivindicacao'); END IF;
    END LOOP;
  END IF;

  return query
  with selecionadas as (
    select n.id
    from public.notificacoes n
    where n.execucao_integracao_id is not distinct from p_execucao_id and n.status in ('pendente','falha')
      and n.canal = 'whatsapp'
      and (n.tipo in ('acesso_proximo_vencimento','acesso_vencido','renovacao_confirmada','mensagem_manual')
        or (p_execucao_id is null and n.tipo='comunicado_turma'))
      and (p_alvo_grupo is null or (n.id=p_alvo_grupo and n.destinatario_tipo='GRUPO'))
      and n.agendada_para <= pg_catalog.now()
      and n.tentativas < 5
      and (p_execucao_id is not null or (n.envio_iniciado_em is null and magika_private.motivo_obsolescencia_notificacao(n) is null))
    order by n.agendada_para,n.created_at
    for update skip locked
    limit p_limite
  ),
  atualizadas as (
    update public.notificacoes n
       set status='processando', tentativas=n.tentativas+1, ultimo_erro=null,
           worker_id=p_worker_id, lease_token=gen_random_uuid(),
           executor_integracao_lease_id=p_identidade, credencial_envio_integracao_sha256=null, retorno_integracao_em=null,
           lease_expires_at=pg_catalog.now() + (p_lease_segundos * interval '1 second'),
           envio_iniciado_em=null, updated_at=pg_catalog.now()
      from selecionadas s where n.id=s.id and n.execucao_integracao_id is not distinct from p_execucao_id
    returning n.id,n.aluno_id,n.grupo_id,n.tipo,n.mensagem,n.tentativas,
              n.worker_id,n.lease_token,n.lease_expires_at
  )
  select u.id,u.aluno_id,a.nome,a.telefone,u.grupo_id,g.nome,u.tipo,u.mensagem,
         u.tentativas,u.worker_id,u.lease_token,u.lease_expires_at
  from atualizadas u
  left join public.alunos a on a.id=u.aluno_id
  left join public.grupos_whatsapp g on g.id=u.grupo_id
  where a.id is not null or u.tipo='comunicado_turma';
end;
$function$;


CREATE OR REPLACE FUNCTION integracao_privada.reivindicar_notificacoes(p_limite integer, p_worker_id uuid, p_lease_segundos integer, p_execucao_id uuid, p_identidade uuid)
 RETURNS TABLE(notificacao_id uuid, aluno_id uuid, aluno_nome text, telefone text, grupo_id uuid, grupo_nome text, tipo text, mensagem text, tentativas integer, worker_id uuid, lease_token uuid, lease_expires_at timestamp with time zone)
 LANGUAGE plpgsql SET search_path TO ''
AS $function$
BEGIN
 RETURN QUERY SELECT * FROM integracao_privada.reivindicar_notificacoes_destino(
   p_limite,p_worker_id,p_lease_segundos,p_execucao_id,p_identidade,null);
END $function$;

create function public.reivindicar_comunicado_turma(p_notificacao_id uuid,p_worker_id uuid,p_lease_segundos integer)
returns table(notificacao_id uuid, aluno_id uuid, aluno_nome text, telefone text, grupo_id uuid, grupo_nome text, tipo text, mensagem text, tentativas integer, worker_id uuid, lease_token uuid, lease_expires_at timestamptz)
language plpgsql security definer set search_path='' as $$
begin
 perform magika_private.limite_worker_vinculado(p_worker_id,'notificacao');
 if p_notificacao_id is null then return; end if;
 return query select * from integracao_privada.reivindicar_notificacoes_destino(
   1,p_worker_id,p_lease_segundos,null,null,p_notificacao_id);
end $$;

CREATE OR REPLACE FUNCTION public.reservar_envio_notificacao(p_notificacao_id uuid,p_worker_id uuid,p_lease_token uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE t magika_private.tentativas_notificacao%ROWTYPE; destino text;
BEGIN
 IF NOT public.iniciar_envio_notificacao(p_notificacao_id,p_worker_id,p_lease_token) THEN RETURN NULL; END IF;
 UPDATE magika_private.tentativas_notificacao a SET referencia_transporte=upper(replace(a.id::text,'-',''))
 FROM public.notificacoes n
 WHERE n.id=p_notificacao_id AND a.notificacao_id=n.id AND a.tentativa=n.tentativas
 AND a.worker_id=p_worker_id AND a.usuario_id=auth.uid() AND a.marcador=n.envio_iniciado_em
 AND n.worker_id=p_worker_id AND n.lease_token=p_lease_token AND a.referencia_transporte IS NULL
 RETURNING a.* INTO t;
 IF NOT FOUND THEN RAISE EXCEPTION 'Reserva sem tentativa correspondente' USING ERRCODE='42501'; END IF;
 SELECT destino_grupo_jid INTO destino FROM public.notificacoes WHERE id=p_notificacao_id;
 RETURN jsonb_build_object('tentativaId',t.id,'notificacaoId',t.notificacao_id,'workerId',t.worker_id,
 'sessaoId',t.sessao_id,'messageId',t.referencia_transporte) || case when destino is null then '{}'::jsonb
 else jsonb_build_object('destinatarioTipo','GRUPO','destinoJid',destino) end;
END $$;

revoke all on function integracao_privada.reivindicar_notificacoes_destino(integer,uuid,integer,uuid,uuid,uuid),
  magika_private.destino_comunicado_turma(uuid,uuid), magika_private.proteger_comunicado_turma(),
  public.enfileirar_comunicado_turma(uuid,text,uuid), public.consultar_destino_comunicado(uuid,uuid,uuid),
  public.reivindicar_comunicado_turma(uuid,uuid,integer)
  from public,anon,authenticated,service_role,magika_integracao,magika_integracao_api,magika_simulador;
grant execute on function public.enfileirar_comunicado_turma(uuid,text,uuid),
  public.consultar_destino_comunicado(uuid,uuid,uuid), public.reivindicar_comunicado_turma(uuid,uuid,integer) to authenticated;

-- O aceite de transporte coletivo não é um recibo de entrega ou leitura.
alter table public.notificacoes add column aceite_transporte_em timestamptz;
create function public.registrar_aceite_comunicado(p_notificacao_id uuid,p_worker_id uuid,p_lease_token uuid,p_referencia text)
returns boolean language plpgsql security definer set search_path='' as $$
begin
  perform magika_private.limite_worker_vinculado(p_worker_id,'notificacao');
  update public.notificacoes n set aceite_transporte_em=coalesce(n.aceite_transporte_em,clock_timestamp())
  where n.id=p_notificacao_id and n.destinatario_tipo='GRUPO' and n.status='processando'
    and n.worker_id=p_worker_id and n.lease_token=p_lease_token and n.lease_expires_at>clock_timestamp()
    and n.destino_grupo_jid is not null and exists(
      select 1 from magika_private.tentativas_notificacao t where t.notificacao_id=n.id
        and t.tentativa=n.tentativas and t.marcador=n.envio_iniciado_em
        and t.worker_id=p_worker_id and t.usuario_id=auth.uid() and t.referencia_transporte=p_referencia
        and exists (select 1 from magika_private.evidencias_notificacao e
          where e.tentativa_id=t.id and e.fase='preparada' and e.origem='journal_worker')
    );
  return found;
end $$;
revoke all on function public.registrar_aceite_comunicado(uuid,uuid,uuid,text)
  from public,anon,authenticated,service_role,magika_integracao,magika_integracao_api,magika_simulador;
grant execute on function public.registrar_aceite_comunicado(uuid,uuid,uuid,text) to authenticated;
alter table public.notificacoes add constraint comunicado_enviado_exige_aceite
  check (destinatario_tipo<>'GRUPO' or status<>'enviada' or aceite_transporte_em is not null);
commit;
