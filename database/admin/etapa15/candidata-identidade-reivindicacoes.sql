-- Laboratorio: protege as quatro entradas legadas sem alterar contratos de retorno.
-- A identidade autenticada deve ter vinculo previamente provisionado.
BEGIN;
DO $$ BEGIN IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' OR session_user <> 'postgres' THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $$;
CREATE FUNCTION magika_private.limite_worker_vinculado(p_worker uuid,p_finalidade text)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE b uuid; s uuid;
BEGIN
 SELECT v.sessao_id, sb.bot_id INTO s,b
 FROM magika_private.vinculos_workers_operacionais v
 JOIN public.sessoes_bot sb ON sb.id=v.sessao_id
 WHERE v.worker_id=p_worker AND v.usuario_id=auth.uid();
 RETURN magika_private.validar_vinculo_worker_operacional(p_worker,b,s,p_finalidade);
END $$;
REVOKE ALL ON FUNCTION magika_private.limite_worker_vinculado(uuid,text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.reivindicar_remocao_especifica_grupo_whatsapp(p_worker_id uuid, p_operacao_id uuid, p_lease_segundos integer DEFAULT 180)
 RETURNS TABLE(operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, participacao_id uuid, aluno_id uuid, aluno_telefone text, grupo_id uuid, grupo_jid text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_aluno_id uuid;
  v_grupo_id uuid;
begin
  -- Autorizar antes de qualquer leitura ou mutacao de operacao.
  perform magika_private.limite_worker_vinculado(p_worker_id,'remocao');
  if p_worker_id is null or p_operacao_id is null then
    raise exception 'Worker e operação são obrigatórios.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  -- Obtém a chave lógica sem bloquear a linha; depois serializa aluno/grupo.
  select o.aluno_id, o.grupo_id
  into v_aluno_id, v_grupo_id
  from public.operacoes_grupo_whatsapp o
  where o.id = p_operacao_id and o.acao = 'remover';

  if not found then
    raise exception 'Operação de remoção não encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_aluno_id::text || ':' || v_grupo_id::text, 0)
  );

  update public.operacoes_grupo_whatsapp o
  set status = 'pendente',
      ultimo_erro = 'Lease expirado antes da chamada externa; retomada segura.',
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.id = p_operacao_id
    and o.acao = 'remover'
    and o.status = 'processando'
    and (o.lease_expires_at is null or o.lease_expires_at <= pg_catalog.now())
    and o.chamada_externa_iniciada_em is null
    and o.mutacao_inicio_em is null;

  update public.operacoes_grupo_whatsapp o
  set status = 'indeterminada',
      ultimo_erro = 'Lease expirado; resultado externo precisa ser reconciliado.',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.id = p_operacao_id
    and o.acao = 'remover'
    and o.status = 'processando'
    and (o.lease_expires_at is null or o.lease_expires_at <= pg_catalog.now())
    and (o.chamada_externa_iniciada_em is not null or o.mutacao_inicio_em is not null)
    and not (o.mutacao_protocolo and o.mutacao_inicio_em is null);

  return query
  with candidato as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join lateral (
      select part.id, part.status
      from public.participacoes_grupo part
      where part.aluno_id = o.aluno_id
        and part.grupo_id = o.grupo_id
      order by part.created_at desc, part.id desc
      limit 1
    ) part on part.status = 'remocao_pendente'
    join public.alunos a
      on a.id = o.aluno_id
     and nullif(pg_catalog.btrim(a.telefone), '') is not null
    join public.grupos_whatsapp g
      on g.id = o.grupo_id
     and g.ativo = true
     and g.autorizado = true
     and g.disponivel_no_whatsapp = true
     and g.modo_operacao = 'operacao_controlada'
     and right(g.whatsapp_group_id, 5) = '@g.us'
    where o.id = p_operacao_id
      and o.acao = 'remover'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
      and o.tentativas < magika_private.limite_worker_vinculado(p_worker_id,'remocao')
      and not exists (
        select 1 from public.periodos_acesso pa
        where pa.aluno_id = o.aluno_id
          and pa.grupo_id = o.grupo_id
          and pa.status in ('ativo','agendado')
          and pa.termina_em > pg_catalog.now()
      )
      and not exists (
        select 1 from public.operacoes_grupo_whatsapp addop
        where addop.aluno_id = o.aluno_id
          and addop.grupo_id = o.grupo_id
          and addop.acao = 'adicionar'
          and addop.status in ('pendente','processando','falha','indeterminada')
      )
    for update of o skip locked
  ),
  atualizada as (
    update public.operacoes_grupo_whatsapp o
    set status = 'processando',
        tentativas = o.tentativas + 1,
        worker_id = p_worker_id,
        lease_token = pg_catalog.gen_random_uuid(),
        lease_expires_at = pg_catalog.now() + pg_catalog.make_interval(secs => p_lease_segundos),
        iniciado_em = pg_catalog.now(),
        updated_at = pg_catalog.now(),
        ultimo_erro = null
    from candidato c
    where o.id = c.id
    returning o.*
  )
  select u.id, u.lease_token, u.lease_expires_at,
    part.id, a.id, a.telefone, g.id, g.whatsapp_group_id
  from atualizada u
  join lateral (
    select part.id
    from public.participacoes_grupo part
    where part.aluno_id = u.aluno_id
      and part.grupo_id = u.grupo_id
    order by part.created_at desc, part.id desc
    limit 1
  ) part on true
  join public.alunos a on a.id = u.aluno_id
  join public.grupos_whatsapp g on g.id = u.grupo_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reivindicar_operacoes_grupo_whatsapp(p_worker_id uuid, p_limite integer DEFAULT 5, p_lease_segundos integer DEFAULT 120)
 RETURNS TABLE(operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, pagamento_id uuid, matricula_id uuid, aluno_id uuid, aluno_telefone text, grupo_id uuid, grupo_jid text, comprado_em timestamp with time zone, duracao_dias integer, turma_inicio_em timestamp with time zone, fuso_horario text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  -- Autorizar antes de qualquer leitura ou mutacao de operacao.
  perform magika_private.limite_worker_vinculado(p_worker_id,'inclusao');
  if p_worker_id is null then raise exception 'worker_id é obrigatório.'; end if;
  if p_limite is null or p_limite < 1 or p_limite > 50 then
    raise exception 'Limite deve estar entre 1 e 50.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  update public.operacoes_grupo_whatsapp as op
  set status = 'pendente',
      ultimo_erro = 'Lease expirado antes da chamada externa; retomada segura.',
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now()
  where op.acao = 'adicionar'
    and op.status = 'processando'
    and op.lease_expires_at <= pg_catalog.now()
    and op.chamada_externa_iniciada_em is null
    and op.mutacao_inicio_em is null;

  update public.operacoes_grupo_whatsapp as op
  set status = 'indeterminada',
      ultimo_erro = 'Lease expirado; resultado externo precisa ser reconciliado antes de nova tentativa.',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where op.acao = 'adicionar'
    and op.status = 'processando'
    and op.lease_expires_at <= pg_catalog.now()
    and (op.chamada_externa_iniciada_em is not null or op.mutacao_inicio_em is not null)
    and not (op.mutacao_protocolo and op.mutacao_inicio_em is null);

  return query
  with candidatos as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join public.pagamentos pg
      on pg.id = o.pagamento_id
     and pg.status = 'aprovado'
     and pg.duracao_dias_contratada > 0
    join public.matriculas m
      on m.id = o.matricula_id
     and m.aluno_id = o.aluno_id
     and m.status = 'ativa'
    join public.alunos al
      on al.id = o.aluno_id
     and nullif(btrim(al.telefone), '') is not null
    join public.grupos_whatsapp g
      on g.id = o.grupo_id
     and g.ativo = true
     and g.autorizado = true
     and g.disponivel_no_whatsapp = true
     and g.modo_operacao = 'operacao_controlada'
     and right(g.whatsapp_group_id, 5) = '@g.us'
    where o.acao = 'adicionar'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
      and o.tentativas < magika_private.limite_worker_vinculado(p_worker_id,'inclusao')
    order by o.agendada_para, o.created_at
    for update of o skip locked
    limit p_limite
  ),
  atualizadas as (
    update public.operacoes_grupo_whatsapp o
    set status = 'processando',
        tentativas = o.tentativas + 1,
        worker_id = p_worker_id,
        lease_token = pg_catalog.gen_random_uuid(),
        lease_expires_at = pg_catalog.now()
          + pg_catalog.make_interval(secs => p_lease_segundos),
        iniciado_em = pg_catalog.now(),
        updated_at = pg_catalog.now(),
        ultimo_erro = null
    from candidatos c
    where o.id = c.id
    returning o.*
  )
  select
    a.id,
    a.lease_token,
    a.lease_expires_at,
    a.pagamento_id,
    a.matricula_id,
    a.aluno_id,
    al.telefone,
    a.grupo_id,
    g.whatsapp_group_id,
    pg.comprado_em,
    pg.duracao_dias_contratada,
    t.inicio_em,
    t.fuso_horario
  from atualizadas a
  join public.alunos al on al.id = a.aluno_id
  join public.grupos_whatsapp g on g.id = a.grupo_id
  join public.pagamentos pg on pg.id = a.pagamento_id
  join public.matriculas m on m.id = a.matricula_id
  join public.turmas t on t.id = m.turma_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reivindicar_remocoes_grupo_whatsapp(p_worker_id uuid, p_limite integer DEFAULT 5, p_lease_segundos integer DEFAULT 120)
 RETURNS TABLE(operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, participacao_id uuid, aluno_id uuid, aluno_telefone text, grupo_id uuid, grupo_jid text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  -- Autorizar antes de qualquer leitura ou mutacao de operacao.
  perform magika_private.limite_worker_vinculado(p_worker_id,'remocao');
  if p_worker_id is null then
    raise exception 'worker_id é obrigatório.';
  end if;
  if p_limite is null or p_limite < 1 or p_limite > 50 then
    raise exception 'Limite deve estar entre 1 e 50.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  update public.operacoes_grupo_whatsapp o
  set status = 'pendente',
      ultimo_erro = 'Lease expirado antes da chamada externa; retomada segura.',
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.acao = 'remover'
    and o.status = 'processando'
    and o.lease_expires_at <= pg_catalog.now()
    and o.chamada_externa_iniciada_em is null
    and o.mutacao_inicio_em is null;

  update public.operacoes_grupo_whatsapp o
  set status = 'indeterminada',
      ultimo_erro = 'Lease de remoção expirado; consulte os participantes antes de reconciliar.',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.acao = 'remover'
    and o.status = 'processando'
    and o.lease_expires_at <= pg_catalog.now()
    and (o.chamada_externa_iniciada_em is not null or o.mutacao_inicio_em is not null)
    and not (o.mutacao_protocolo and o.mutacao_inicio_em is null);

  return query
  with candidatos as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join public.participacoes_grupo pg
      on pg.aluno_id = o.aluno_id
     and pg.grupo_id = o.grupo_id
     and pg.status = 'remocao_pendente'
    join public.alunos a
      on a.id = o.aluno_id
     and nullif(btrim(a.telefone), '') is not null
    join public.grupos_whatsapp g
      on g.id = o.grupo_id
     and g.ativo = true
     and g.autorizado = true
     and g.disponivel_no_whatsapp = true
     and g.modo_operacao = 'operacao_controlada'
     and right(g.whatsapp_group_id, 5) = '@g.us'
    where o.acao = 'remover'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
      and o.tentativas < magika_private.limite_worker_vinculado(p_worker_id,'remocao')
      and not exists (
        select 1
        from public.periodos_acesso pa
        where pa.aluno_id = o.aluno_id
          and pa.grupo_id = o.grupo_id
          and pa.status in ('ativo','agendado')
          and pa.termina_em > pg_catalog.now()
      )
    order by o.agendada_para, o.created_at
    for update of o skip locked
    limit p_limite
  ),
  atualizadas as (
    update public.operacoes_grupo_whatsapp o
    set status = 'processando',
        tentativas = o.tentativas + 1,
        worker_id = p_worker_id,
        lease_token = pg_catalog.gen_random_uuid(),
        lease_expires_at = pg_catalog.now()
          + pg_catalog.make_interval(secs => p_lease_segundos),
        iniciado_em = pg_catalog.now(),
        updated_at = pg_catalog.now(),
        ultimo_erro = null
    from candidatos c
    where o.id = c.id
    returning o.*
  )
  select
    a.id,
    a.lease_token,
    a.lease_expires_at,
    pg.id,
    al.id,
    al.telefone,
    g.id,
    g.whatsapp_group_id
  from atualizadas a
  join public.participacoes_grupo pg
    on pg.aluno_id = a.aluno_id
   and pg.grupo_id = a.grupo_id
  join public.alunos al on al.id = a.aluno_id
  join public.grupos_whatsapp g on g.id = a.grupo_id;
end;
$function$;

create or replace function public.reivindicar_inclusao_especifica_grupo_whatsapp(
  p_worker_id uuid,
  p_operacao_id uuid,
  p_lease_segundos integer default 240
)
returns table(
  operacao_id uuid,
  lease_token uuid,
  lease_expires_at timestamptz,
  pagamento_id uuid,
  matricula_id uuid,
  aluno_id uuid,
  aluno_telefone text,
  grupo_id uuid,
  grupo_jid text,
  comprado_em timestamptz,
  duracao_dias integer,
  turma_inicio_em timestamptz,
  fuso_horario text,
  tipo_concessao text,
  periodo_origem_id uuid,
  periodo_base_id uuid
)
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_aluno_id uuid;
  v_grupo_id uuid;
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_plano jsonb;
begin
  -- Autorizar antes de qualquer leitura ou mutacao de operacao.
  perform magika_private.limite_worker_vinculado(p_worker_id,'inclusao');
  if p_worker_id is null or p_operacao_id is null then
    raise exception 'Worker e operacao sao obrigatorios.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  select o.aluno_id, o.grupo_id into v_aluno_id, v_grupo_id
  from public.operacoes_grupo_whatsapp o
  where o.id = p_operacao_id and o.acao = 'adicionar';

  if not found then
    raise exception 'Operacao de inclusao nao encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_aluno_id::text || ':' || v_grupo_id::text, 0)
  );

  update public.operacoes_grupo_whatsapp o
  set status = 'indeterminada',
      ultimo_erro = 'Lease expirado; reconciliacao externa obrigatoria antes de nova tentativa.',
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.id = p_operacao_id and o.acao = 'adicionar'
    and o.status = 'processando'
    and (o.lease_expires_at is null or o.lease_expires_at <= pg_catalog.now());

  select * into v_op from public.operacoes_grupo_whatsapp o
  where o.id = p_operacao_id and o.tipo_concessao = 'renovacao'
    and o.status in ('pendente','falha') and o.agendada_para <= pg_catalog.now()
  for update;
  if found then
    v_plano := public.calcular_renovacao_whatsapp(v_op);
    if v_plano ? 'motivo' then
      perform public.bloquear_renovacao_whatsapp(v_op.id,v_plano->>'motivo');
      return;
    end if;
  end if;


  -- Per?odos de origem nunca s?o substitu?dos. Uma solicita??o futura
  -- conserva a fila e a elegibilidade volta a ser avaliada quando vencer a espera.
  update public.operacoes_grupo_whatsapp o
  set agendada_para = case when p.status in ('ativo','agendado') and p.inicio_em > clock_timestamp()
        and p.termina_em > p.inicio_em then p.inicio_em else o.agendada_para end,
      ultimo_erro = case when p.status in ('ativo','agendado') and p.inicio_em > clock_timestamp()
        and p.termina_em > p.inicio_em then 'periodo_origem_aguardando_vigencia'
        else 'periodo_origem_sem_vigencia' end
  from public.periodos_acesso p
  where o.id=p_operacao_id and o.tipo_concessao='reinsercao'
    and o.status in ('pendente','falha') and p.id=o.periodo_origem_id
    and p.aluno_id=o.aluno_id and p.grupo_id=o.grupo_id
    and not public.periodo_vigente_para_reinsercao(p,pg_catalog.clock_timestamp());

  return query
  with candidato as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join public.alunos a on a.id = o.aluno_id
      and public.pn_cadastrado_elegivel(a.telefone) is not null
    join public.grupos_whatsapp g on g.id = o.grupo_id
      and g.ativo = true and g.autorizado = true
      and g.disponivel_no_whatsapp = true
      and g.modo_operacao = 'operacao_controlada'
      and right(g.whatsapp_group_id, 5) = '@g.us'
    where o.id = p_operacao_id and o.acao = 'adicionar'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
      and o.tentativas < magika_private.limite_worker_vinculado(p_worker_id,'inclusao')
      and (
        (o.tipo_concessao = 'primeira_concessao'
          and exists (select 1 from public.primeira_concessao_operacional(o)))
        or
        (o.tipo_concessao = 'renovacao' and v_plano is not null and not (v_plano ? 'motivo'))
        or
        (o.tipo_concessao = 'reinsercao'
          and o.pagamento_id is null and o.matricula_id is null
          and o.periodo_origem_id is not null
          and exists (
            select 1 from public.periodos_acesso pa
            where pa.id = o.periodo_origem_id and pa.aluno_id = o.aluno_id
              and pa.grupo_id = o.grupo_id
              and public.periodo_vigente_para_reinsercao(pa,pg_catalog.clock_timestamp())
          ))
      )
      and not exists (
        select 1
        from public.operacoes_grupo_whatsapp rem
        where rem.aluno_id = o.aluno_id
          and rem.grupo_id = o.grupo_id
          and rem.acao = 'remover'
          and rem.status in ('processando','indeterminada')
      )
    for update of o skip locked
  ),
  atualizada as (
    update public.operacoes_grupo_whatsapp o
    set status = 'processando',
        tentativas = o.tentativas + 1,
        worker_id = p_worker_id,
        lease_token = pg_catalog.gen_random_uuid(),
        lease_expires_at = pg_catalog.now() + pg_catalog.make_interval(secs => p_lease_segundos),
        iniciado_em = pg_catalog.now(), updated_at = pg_catalog.now(), ultimo_erro = null
    from candidato c where o.id = c.id
    returning o.*
  )
  select a.id, a.lease_token, a.lease_expires_at,
    a.pagamento_id, a.matricula_id, a.aluno_id, al.telefone,
    a.grupo_id, g.whatsapp_group_id, pg.comprado_em,
    coalesce(nullif(pg.duracao_dias_contratada,0), pr.duracao_dias),
    t.inicio_em, case when a.tipo_concessao = 'renovacao'
      then coalesce(a.renovacao_referencia->>'fuso',public.fuso_renovacao_grupo_whatsapp(a.grupo_id, pg.produto_id))
      else coalesce(t.fuso_horario, 'America/Recife') end,
    a.tipo_concessao, a.periodo_origem_id, a.periodo_base_id
  from atualizada a
  join public.alunos al on al.id = a.aluno_id
  join public.grupos_whatsapp g on g.id = a.grupo_id
  left join public.pagamentos pg on pg.id = a.pagamento_id
  left join public.matriculas m on m.id = a.matricula_id
  left join public.produtos pr on pr.id = coalesce(pg.produto_id, m.produto_id)
  left join public.turmas t on t.id = m.turma_id;
end;
$function$;
COMMIT;
