begin;

alter table public.notificacoes
  add column executor_integracao_lease_id uuid references auth.users(id),
  add column credencial_envio_integracao_sha256 text,
  add column retorno_integracao_em timestamptz,
  add constraint notificacao_lease_apenas_integracao check (
    execucao_integracao_id is not null or
    (executor_integracao_lease_id is null and credencial_envio_integracao_sha256 is null and retorno_integracao_em is null)
  );

CREATE OR REPLACE FUNCTION integracao_privada.processar_acessos_vencidos(p_execucao_id uuid)
 RETURNS TABLE(periodos_vencidos integer, participacoes_sinalizadas integer)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_operacoes_criadas integer := 0;
begin
  update public.periodos_acesso
     set status = 'vencido'
   where execucao_integracao_id is not distinct from p_execucao_id and status = 'ativo'
     and termina_em <= pg_catalog.now();

  get diagnostics periodos_vencidos = row_count;

  update public.participacoes_grupo pg
     set status = 'remocao_pendente'
   where pg.execucao_integracao_id is not distinct from p_execucao_id and pg.status = 'membro'
     and exists (
       select 1
         from public.periodos_acesso pa
        where pa.execucao_integracao_id is not distinct from p_execucao_id and pa.aluno_id = pg.aluno_id
          and pa.grupo_id = pg.grupo_id
          and pa.status = 'vencido'
          and pa.termina_em <= pg_catalog.now()
     )
     and not exists (
       select 1
         from public.periodos_acesso pa_validos
        where pa_validos.execucao_integracao_id is not distinct from p_execucao_id and pa_validos.aluno_id = pg.aluno_id
          and pa_validos.grupo_id = pg.grupo_id
          and pa_validos.status in ('ativo', 'agendado')
          and pa_validos.termina_em > pg_catalog.now()
     );

  get diagnostics participacoes_sinalizadas = row_count;

  insert into public.operacoes_grupo_whatsapp (
    pagamento_id,
    matricula_id,
    aluno_id,
    grupo_id,
    acao,
    status,
    agendada_para, execucao_integracao_id
  )
  select
    null,
    null,
    pg.aluno_id,
    pg.grupo_id,
    'remover',
    'pendente',
    pg_catalog.now(), p_execucao_id
  from public.participacoes_grupo pg
  where pg.execucao_integracao_id is not distinct from p_execucao_id and pg.status = 'remocao_pendente'
    and not exists (
      select 1
      from public.periodos_acesso pa
      where pa.execucao_integracao_id is not distinct from p_execucao_id and pa.aluno_id = pg.aluno_id
        and pa.grupo_id = pg.grupo_id
        and pa.status in ('ativo','agendado')
        and pa.termina_em > pg_catalog.now()
    )
  on conflict (aluno_id, grupo_id, acao)
    where acao = 'remover'
      and status in ('pendente','processando','falha','indeterminada')
  do nothing;

  get diagnostics v_operacoes_criadas = row_count;

  return next;
end;
$function$;

revoke all on function integracao_privada.processar_acessos_vencidos(uuid) from public, anon, authenticated, service_role, magika_integracao;

CREATE FUNCTION public.processar_acessos_vencidos_integracao(p_execucao_id uuid)
 RETURNS TABLE(periodos_vencidos integer, participacoes_sinalizadas integer)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return query select * from integracao_privada.processar_acessos_vencidos(p_execucao_id);
end;
$function$;

revoke all on function public.processar_acessos_vencidos_integracao(uuid) from public, anon, authenticated, service_role, magika_integracao;

grant execute on function public.processar_acessos_vencidos_integracao(uuid) to magika_integracao;

CREATE OR REPLACE FUNCTION integracao_privada.gerar_notificacoes_automaticas(p_execucao_id uuid)
 RETURNS TABLE(tipo text, quantidade bigint)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_proximos bigint := 0;
  v_vencidos bigint := 0;
  v_remocoes bigint := 0;
begin
  perform integracao_privada.processar_acessos_vencidos(p_execucao_id);

  insert into public.notificacoes (
    aluno_id, grupo_id, periodo_acesso_id, tipo, canal,
    status, chave_evento, mensagem, dados, agendada_para, execucao_integracao_id
  )
  select
    pa.aluno_id, pa.grupo_id, pa.id,
    'acesso_proximo_vencimento', 'whatsapp', 'pendente',
    'acesso_proximo_vencimento:' || pa.id::text,
    'Olá, ' || a.nome || '! Seu acesso ao grupo ' || g.nome ||
      ' está próximo do vencimento, em ' ||
      pg_catalog.to_char(pa.termina_em at time zone 'America/Recife', 'DD/MM/YYYY') ||
      '. Se desejar continuar, entre em contato para renovar.',
    pg_catalog.jsonb_build_object(
      'termina_em', pa.termina_em,
      'dias_para_vencer', pg_catalog.ceil(
        extract(epoch from (pa.termina_em - pg_catalog.now())) / 86400
      )
    ),
    pg_catalog.now(), p_execucao_id
  from public.periodos_acesso pa
  join public.alunos a on a.id = pa.aluno_id
  join public.grupos_whatsapp g on g.id = pa.grupo_id
  where pa.execucao_integracao_id is not distinct from p_execucao_id and pa.status = 'ativo'
    and pa.grupo_id is not null
    and pa.termina_em > pg_catalog.now()
    and pa.termina_em <= pg_catalog.now() + interval '7 days'
  on conflict (chave_evento) do nothing;

  get diagnostics v_proximos = row_count;

  insert into public.notificacoes (
    aluno_id, grupo_id, periodo_acesso_id, tipo, canal,
    status, chave_evento, mensagem, dados, agendada_para, execucao_integracao_id
  )
  select
    pa.aluno_id, pa.grupo_id, pa.id,
    'acesso_vencido', 'whatsapp', 'pendente',
    'acesso_vencido:' || pa.id::text,
    'Olá, ' || a.nome || '! Seu período de acesso ao grupo ' || g.nome ||
      ' terminou em ' ||
      pg_catalog.to_char(pa.termina_em at time zone 'America/Recife', 'DD/MM/YYYY') ||
      '. Caso queira continuar, entre em contato para renovar.',
    pg_catalog.jsonb_build_object('termina_em', pa.termina_em),
    pg_catalog.now(), p_execucao_id
  from public.periodos_acesso pa
  join public.alunos a on a.id = pa.aluno_id
  join public.grupos_whatsapp g on g.id = pa.grupo_id
  where pa.execucao_integracao_id is not distinct from p_execucao_id and pa.status = 'vencido' and pa.grupo_id is not null
  on conflict (chave_evento) do nothing;

  get diagnostics v_vencidos = row_count;

  insert into public.notificacoes (
    aluno_id, grupo_id, tipo, canal, status,
    chave_evento, mensagem, dados, agendada_para, execucao_integracao_id
  )
  select
    pg.aluno_id, pg.grupo_id,
    'remocao_pendente', 'whatsapp', 'pendente',
    'remocao_pendente:' || pg.id::text,
    'A participação de ' || a.nome || ' no grupo ' || g.nome ||
      ' está pendente de remoção por término do acesso.',
    pg_catalog.jsonb_build_object('participacao_id', pg.id),
    pg_catalog.now(), p_execucao_id
  from public.participacoes_grupo pg
  join public.alunos a on a.id = pg.aluno_id
  join public.grupos_whatsapp g on g.id = pg.grupo_id
  where pg.execucao_integracao_id is not distinct from p_execucao_id and pg.status = 'remocao_pendente'
  on conflict (chave_evento) do nothing;

  get diagnostics v_remocoes = row_count;

  return query
  select 'acesso_proximo_vencimento'::text, v_proximos
  union all select 'acesso_vencido'::text, v_vencidos
  union all select 'remocao_pendente'::text, v_remocoes;
end;
$function$;

revoke all on function integracao_privada.gerar_notificacoes_automaticas(uuid) from public, anon, authenticated, service_role, magika_integracao;

CREATE FUNCTION public.gerar_notificacoes_automaticas_integracao(p_execucao_id uuid)
 RETURNS TABLE(tipo text, quantidade bigint)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return query select * from integracao_privada.gerar_notificacoes_automaticas(p_execucao_id);
end;
$function$;

revoke all on function public.gerar_notificacoes_automaticas_integracao(uuid) from public, anon, authenticated, service_role, magika_integracao;

grant execute on function public.gerar_notificacoes_automaticas_integracao(uuid) to magika_integracao;

CREATE OR REPLACE FUNCTION integracao_privada.reivindicar_notificacoes(p_limite integer, p_worker_id uuid, p_lease_segundos integer, p_execucao_id uuid, p_identidade uuid)
 RETURNS TABLE(notificacao_id uuid, aluno_id uuid, aluno_nome text, telefone text, grupo_id uuid, grupo_nome text, tipo text, mensagem text, tentativas integer, worker_id uuid, lease_token uuid, lease_expires_at timestamp with time zone)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
     and ((n.lease_expires_at is not null and n.lease_expires_at <= pg_catalog.now())
       or (n.lease_expires_at is null and n.updated_at < pg_catalog.now() - interval '15 minutes'));

  return query
  with selecionadas as (
    select n.id
    from public.notificacoes n
    where n.execucao_integracao_id is not distinct from p_execucao_id and n.status in ('pendente','falha')
      and n.canal = 'whatsapp'
      and n.tipo in ('acesso_proximo_vencimento','acesso_vencido','renovacao_confirmada','mensagem_manual')
      and n.agendada_para <= pg_catalog.now()
      and n.tentativas < 5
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
  join public.alunos a on a.id=u.aluno_id
  left join public.grupos_whatsapp g on g.id=u.grupo_id;
end;
$function$;

revoke all on function integracao_privada.reivindicar_notificacoes(integer,uuid,integer,uuid,uuid) from public, anon, authenticated, service_role, magika_integracao;

CREATE FUNCTION public.reivindicar_notificacoes_integracao(p_execucao_id uuid, p_limite integer DEFAULT 10, p_worker_id uuid DEFAULT NULL::uuid, p_lease_segundos integer DEFAULT 600)
 RETURNS TABLE(notificacao_id uuid, aluno_id uuid, aluno_nome text, telefone text, grupo_id uuid, grupo_nome text, tipo text, mensagem text, tentativas integer, worker_id uuid, lease_token uuid, lease_expires_at timestamp with time zone)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return query select * from integracao_privada.reivindicar_notificacoes(p_limite,p_worker_id,p_lease_segundos,p_execucao_id,auth.uid());
end;
$function$;

revoke all on function public.reivindicar_notificacoes_integracao(uuid,integer,uuid,integer) from public, anon, authenticated, service_role, magika_integracao;

grant execute on function public.reivindicar_notificacoes_integracao(uuid,integer,uuid,integer) to magika_integracao;

create function public.transicionar_notificacao_integracao(
  p_execucao_id uuid,p_notificacao_id uuid,p_worker_id uuid,p_lease_token uuid,
  p_fase text,p_erro text default null
) returns boolean language plpgsql security definer set search_path = '' as $$
declare
  n public.notificacoes%rowtype;
  executor uuid;
  credencial text;
  instante timestamptz;
begin
  if p_execucao_id is null or p_worker_id is null or p_lease_token is null
    or p_fase is null or p_fase not in ('iniciar','retorno','confirmar','falha','indeterminada') then
    return false;
  end if;
  if p_fase='retorno' then
    executor := integracao_privada.identidade('executor');
  else
    perform integracao_privada.verificar_executor(p_execucao_id);
    executor := auth.uid();
  end if;

  select * into n from public.notificacoes
  where id=p_notificacao_id and execucao_integracao_id=p_execucao_id
    and executor_integracao_lease_id=executor
  for update;
  if not found then return false; end if;

  instante := clock_timestamp();
  credencial := encode(sha256(convert_to(p_worker_id::text || ':' || p_lease_token::text,'UTF8')),'hex');
  if p_fase='retorno' then
    if n.status not in ('processando','resultado_indeterminado') or n.envio_iniciado_em is null
      or n.credencial_envio_integracao_sha256 is distinct from credencial then return false; end if;
    update public.notificacoes set retorno_integracao_em=coalesce(retorno_integracao_em,instante),updated_at=instante
      where id=n.id and execucao_integracao_id=p_execucao_id;
    return found;
  end if;

  perform integracao_privada.verificar_executor(p_execucao_id);
  if n.status <> 'processando' or n.worker_id is distinct from p_worker_id
    or n.lease_token is distinct from p_lease_token or n.lease_expires_at is null
    or n.lease_expires_at <= clock_timestamp() then return false; end if;

  if p_fase='iniciar' and n.envio_iniciado_em is null then
    update public.notificacoes set envio_iniciado_em=instante,credencial_envio_integracao_sha256=credencial,
      lease_expires_at=instante+interval '10 minutes',updated_at=instante
      where id=n.id and execucao_integracao_id=p_execucao_id;
    return found;
  elsif p_fase='confirmar' and n.retorno_integracao_em is not null then
    update public.notificacoes set status='enviada',enviada_em=instante,
      id_externo='mg-int-notificacao-' || n.id::text,ultimo_erro=null,
      worker_id=null,lease_token=null,lease_expires_at=null,updated_at=instante
      where id=n.id and execucao_integracao_id=p_execucao_id;
    return found;
  elsif (p_fase='falha' and n.envio_iniciado_em is null)
      or (p_fase='indeterminada' and n.envio_iniciado_em is not null) then
    update public.notificacoes set
      status=case when p_fase='falha' then 'falha' else 'resultado_indeterminado' end,
      agendada_para=case when p_fase='falha' then instante+interval '5 minutes' else agendada_para end,
      ultimo_erro=left(coalesce(p_erro,'Falha sem detalhe informado.'),2000),
      worker_id=null,lease_token=null,lease_expires_at=null,updated_at=instante
      where id=n.id and execucao_integracao_id=p_execucao_id;
    return found;
  end if;
  return false;
end;
$$;

revoke all on function public.transicionar_notificacao_integracao(uuid,uuid,uuid,uuid,text,text)
  from public, anon, authenticated, service_role, magika_integracao;
grant execute on function public.transicionar_notificacao_integracao(uuid,uuid,uuid,uuid,text,text)
  to magika_integracao;

create or replace function integracao_privada.proxima_compensacao_whatsapp(p_execucao_id uuid)
returns uuid language sql security definer set search_path = '' as $$
  select o.id from public.operacoes_grupo_whatsapp o
  where o.execucao_integracao_id is not distinct from p_execucao_id and o.compensacao_remocao_id is not null and o.acao='adicionar'
    and (p_execucao_id is null or exists (select 1 from public.operacoes_grupo_whatsapp origem
      where origem.id=o.compensacao_remocao_id and origem.execucao_integracao_id=p_execucao_id
        and origem.aluno_id=o.aluno_id and origem.grupo_id=o.grupo_id and origem.acao='remover'
        and origem.compensacao_operacao_id=o.id and origem.mutacao_reconciliada_em is not null)) and (
    (o.status='processando' and o.lease_expires_at<=clock_timestamp()) or
    (o.status in ('pendente','falha') and o.agendada_para<=clock_timestamp()
      and public.inclusao_elegivel_para_mutacao(o)
      and exists(select 1 from public.grupos_whatsapp g where g.id=o.grupo_id and g.ativo
        and g.autorizado and g.disponivel_no_whatsapp and g.modo_operacao='operacao_controlada')
      and exists(select 1 from public.alunos a where a.id=o.aluno_id and public.pn_cadastrado_elegivel(a.telefone) is not null)
      and not exists(select 1 from public.operacoes_grupo_whatsapp outra where outra.id<>o.id
        and outra.aluno_id=o.aluno_id and outra.grupo_id=o.grupo_id and outra.status='indeterminada'))
  ) order by o.agendada_para,o.created_at,o.id limit 1
$$;

revoke all on function integracao_privada.proxima_compensacao_whatsapp(uuid)
  from public, anon, authenticated, service_role, magika_integracao;
create or replace function public.proxima_compensacao_whatsapp()
returns uuid language sql security definer set search_path = '' as $$
  select integracao_privada.proxima_compensacao_whatsapp(null);
$$;
create function public.proxima_compensacao_integracao(p_execucao_id uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return integracao_privada.proxima_compensacao_whatsapp(p_execucao_id);
end;
$$;
revoke all on function public.proxima_compensacao_integracao(uuid)
  from public, anon, authenticated, service_role, magika_integracao;
grant execute on function public.proxima_compensacao_integracao(uuid) to magika_integracao;

commit;
