begin;

CREATE OR REPLACE FUNCTION public.processar_acessos_vencidos()
 RETURNS TABLE(periodos_vencidos integer, participacoes_sinalizadas integer)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_operacoes_criadas integer := 0;
begin
  update public.periodos_acesso
     set status = 'vencido'
   where execucao_integracao_id is null and status = 'ativo'
     and termina_em <= pg_catalog.now();

  get diagnostics periodos_vencidos = row_count;

  update public.participacoes_grupo pg
     set status = 'remocao_pendente'
   where pg.execucao_integracao_id is null and pg.status = 'membro'
     and exists (
       select 1
         from public.periodos_acesso pa
        where pa.execucao_integracao_id is null and pa.aluno_id = pg.aluno_id
          and pa.grupo_id = pg.grupo_id
          and pa.status = 'vencido'
          and pa.termina_em <= pg_catalog.now()
     )
     and not exists (
       select 1
         from public.periodos_acesso pa_validos
        where pa_validos.execucao_integracao_id is null and pa_validos.aluno_id = pg.aluno_id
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
    agendada_para
  )
  select
    null,
    null,
    pg.aluno_id,
    pg.grupo_id,
    'remover',
    'pendente',
    pg_catalog.now()
  from public.participacoes_grupo pg
  where pg.execucao_integracao_id is null and pg.status = 'remocao_pendente'
    and not exists (
      select 1
      from public.periodos_acesso pa
      where pa.execucao_integracao_id is null and pa.aluno_id = pg.aluno_id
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

CREATE OR REPLACE FUNCTION public.gerar_notificacoes_automaticas()
 RETURNS TABLE(tipo text, quantidade bigint)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_proximos bigint := 0;
  v_vencidos bigint := 0;
  v_remocoes bigint := 0;
begin
  perform public.processar_acessos_vencidos();

  insert into public.notificacoes (
    aluno_id, grupo_id, periodo_acesso_id, tipo, canal,
    status, chave_evento, mensagem, dados, agendada_para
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
    pg_catalog.now()
  from public.periodos_acesso pa
  join public.alunos a on a.id = pa.aluno_id
  join public.grupos_whatsapp g on g.id = pa.grupo_id
  where pa.execucao_integracao_id is null and pa.status = 'ativo'
    and pa.grupo_id is not null
    and pa.termina_em > pg_catalog.now()
    and pa.termina_em <= pg_catalog.now() + interval '7 days'
  on conflict (chave_evento) do nothing;

  get diagnostics v_proximos = row_count;

  insert into public.notificacoes (
    aluno_id, grupo_id, periodo_acesso_id, tipo, canal,
    status, chave_evento, mensagem, dados, agendada_para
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
    pg_catalog.now()
  from public.periodos_acesso pa
  join public.alunos a on a.id = pa.aluno_id
  join public.grupos_whatsapp g on g.id = pa.grupo_id
  where pa.execucao_integracao_id is null and pa.status = 'vencido' and pa.grupo_id is not null
  on conflict (chave_evento) do nothing;

  get diagnostics v_vencidos = row_count;

  insert into public.notificacoes (
    aluno_id, grupo_id, tipo, canal, status,
    chave_evento, mensagem, dados, agendada_para
  )
  select
    pg.aluno_id, pg.grupo_id,
    'remocao_pendente', 'whatsapp', 'pendente',
    'remocao_pendente:' || pg.id::text,
    'A participação de ' || a.nome || ' no grupo ' || g.nome ||
      ' está pendente de remoção por término do acesso.',
    pg_catalog.jsonb_build_object('participacao_id', pg.id),
    pg_catalog.now()
  from public.participacoes_grupo pg
  join public.alunos a on a.id = pg.aluno_id
  join public.grupos_whatsapp g on g.id = pg.grupo_id
  where pg.execucao_integracao_id is null and pg.status = 'remocao_pendente'
  on conflict (chave_evento) do nothing;

  get diagnostics v_remocoes = row_count;

  return query
  select 'acesso_proximo_vencimento'::text, v_proximos
  union all select 'acesso_vencido'::text, v_vencidos
  union all select 'remocao_pendente'::text, v_remocoes;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reivindicar_notificacoes(p_limite integer DEFAULT 10, p_worker_id uuid DEFAULT NULL::uuid, p_lease_segundos integer DEFAULT 600)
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
   where n.execucao_integracao_id is null and n.status = 'processando'
     and ((n.lease_expires_at is not null and n.lease_expires_at <= pg_catalog.now())
       or (n.lease_expires_at is null and n.updated_at < pg_catalog.now() - interval '15 minutes'));

  return query
  with selecionadas as (
    select n.id
    from public.notificacoes n
    where n.execucao_integracao_id is null and n.status in ('pendente','falha')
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
           lease_expires_at=pg_catalog.now() + (p_lease_segundos * interval '1 second'),
           envio_iniciado_em=null, updated_at=pg_catalog.now()
      from selecionadas s where n.id=s.id and n.execucao_integracao_id is null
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

CREATE OR REPLACE FUNCTION public.iniciar_envio_notificacao(p_notificacao_id uuid, p_worker_id uuid, p_lease_token uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare v_atualizadas integer;
begin
  update public.notificacoes
     set envio_iniciado_em=pg_catalog.now(),
         lease_expires_at=pg_catalog.now()+interval '10 minutes',
         updated_at=pg_catalog.now()
   where execucao_integracao_id is null and id=p_notificacao_id and status='processando'
     and worker_id=p_worker_id and lease_token=p_lease_token
     and lease_expires_at>pg_catalog.now() and envio_iniciado_em is null;
  get diagnostics v_atualizadas=row_count;
  return v_atualizadas=1;
end;
$function$;

CREATE OR REPLACE FUNCTION public.marcar_notificacao_com_falha(p_notificacao_id uuid, p_erro text, p_aguardar_segundos integer DEFAULT 300, p_worker_id uuid DEFAULT NULL::uuid, p_lease_token uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare v_atualizadas integer;
begin
  if p_aguardar_segundos is null or p_aguardar_segundos<0 or p_aguardar_segundos>86400 then
    raise exception 'Intervalo de nova tentativa deve estar entre 0 e 86400 segundos.';
  end if;
  update public.notificacoes
     set status='falha',
         ultimo_erro=left(coalesce(nullif(p_erro,''),'Falha sem detalhe informado.'),2000),
         agendada_para=pg_catalog.now()+(p_aguardar_segundos*interval '1 second'),
         worker_id=null,lease_token=null,lease_expires_at=null,
         envio_iniciado_em=null,updated_at=pg_catalog.now()
   where execucao_integracao_id is null and id=p_notificacao_id and status='processando'
     and worker_id=p_worker_id and lease_token=p_lease_token
     and p_worker_id is not null and p_lease_token is not null
     and envio_iniciado_em is null;
  get diagnostics v_atualizadas=row_count;
  return v_atualizadas=1;
end;
$function$;

CREATE OR REPLACE FUNCTION public.marcar_notificacao_enviada(p_notificacao_id uuid, p_id_externo text, p_worker_id uuid DEFAULT NULL::uuid, p_lease_token uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_id_externo text;
  v_atualizadas integer;
begin
  v_id_externo:=nullif(pg_catalog.btrim(p_id_externo),'');
  if v_id_externo is null then
    raise exception 'Identificador externo do envio e obrigatorio.';
  end if;
  update public.notificacoes
     set status='enviada',enviada_em=pg_catalog.now(),id_externo=v_id_externo,
         ultimo_erro=null,worker_id=null,lease_token=null,lease_expires_at=null,
         updated_at=pg_catalog.now()
   where execucao_integracao_id is null and id=p_notificacao_id and status='processando'
     and worker_id=p_worker_id and lease_token=p_lease_token
     and p_worker_id is not null and p_lease_token is not null
     and envio_iniciado_em is not null;
  get diagnostics v_atualizadas=row_count;
  return v_atualizadas=1;
end;
$function$;

CREATE OR REPLACE FUNCTION public.marcar_notificacao_indeterminada(p_notificacao_id uuid, p_erro text, p_worker_id uuid, p_lease_token uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare v_atualizadas integer;
begin
  update public.notificacoes
     set status='resultado_indeterminado',
         ultimo_erro=left(coalesce(nullif(p_erro,''),'Resultado indeterminado; verificar antes de reenviar.'),2000),
         worker_id=null,lease_token=null,lease_expires_at=null,updated_at=pg_catalog.now()
   where execucao_integracao_id is null and id=p_notificacao_id and status='processando'
     and worker_id=p_worker_id and lease_token=p_lease_token
     and p_worker_id is not null and p_lease_token is not null
     and envio_iniciado_em is not null;
  get diagnostics v_atualizadas=row_count;
  return v_atualizadas=1;
end;
$function$;

create or replace function public.proxima_compensacao_whatsapp()
returns uuid language sql security definer set search_path = '' as $$
  select o.id from public.operacoes_grupo_whatsapp o
  where o.execucao_integracao_id is null and o.compensacao_remocao_id is not null and o.acao='adicionar' and (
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

commit;
