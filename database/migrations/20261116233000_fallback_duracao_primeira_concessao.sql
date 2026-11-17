-- Alinha a reivindicação de primeira concessão ao fallback de duração do worker.
begin;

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
begin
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

  return query
  with candidato as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join public.alunos a on a.id = o.aluno_id
      and nullif(pg_catalog.btrim(a.telefone), '') is not null
    join public.grupos_whatsapp g on g.id = o.grupo_id
      and g.ativo = true and g.autorizado = true
      and g.disponivel_no_whatsapp = true
      and g.modo_operacao = 'operacao_controlada'
      and right(g.whatsapp_group_id, 5) = '@g.us'
    where o.id = p_operacao_id and o.acao = 'adicionar'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
      and (
        (o.tipo_concessao = 'primeira_concessao'
          and o.pagamento_id is not null and o.matricula_id is not null
          and exists (
            select 1 from public.pagamentos pg
            join public.matriculas m on m.id = o.matricula_id
            join public.produtos pr on pr.id = coalesce(pg.produto_id, m.produto_id)
            join public.turmas t on t.id = m.turma_id
            join pg_catalog.pg_timezone_names tz on tz.name = t.fuso_horario
            join public.turmas_grupos_whatsapp tg on tg.turma_id = m.turma_id
              and tg.grupo_whatsapp_id = o.grupo_id and tg.ativo = true
            where pg.id = o.pagamento_id and pg.aluno_id = o.aluno_id
              and pg.matricula_id = o.matricula_id and pg.status = 'aprovado'
              and coalesce(pg.duracao_dias_contratada, pr.duracao_dias, 0) > 0
              and m.aluno_id = o.aluno_id and m.status = 'ativa'
              and t.inicio_em is not null
              and (
                ((t.inicio_em at time zone t.fuso_horario)
                  + pg_catalog.make_interval(days => coalesce(pg.duracao_dias_contratada, pr.duracao_dias)))
                at time zone t.fuso_horario
              ) > pg_catalog.now()
          ))
        or
        (o.tipo_concessao = 'renovacao'
          and o.pagamento_id is not null and o.matricula_id is null
          and o.periodo_base_id is not null
          and exists (
            select 1 from public.pagamentos pg
            join public.produtos pr on pr.id = pg.produto_id and pr.tipo = 'periodo_acesso'
            join public.periodos_acesso pa on pa.id = o.periodo_base_id
              and pa.aluno_id = o.aluno_id and pa.grupo_id = o.grupo_id
            where pg.id = o.pagamento_id and pg.aluno_id = o.aluno_id
              and pg.status = 'aprovado' and coalesce(pg.duracao_dias_contratada, pr.duracao_dias) > 0
              and pa.status in ('ativo','agendado') and pa.termina_em > pg_catalog.now()
          ))
        or
        (o.tipo_concessao = 'reinsercao'
          and o.pagamento_id is null and o.matricula_id is null
          and o.periodo_origem_id is not null
          and exists (
            select 1 from public.periodos_acesso pa
            where pa.id = o.periodo_origem_id and pa.aluno_id = o.aluno_id
              and pa.grupo_id = o.grupo_id and pa.status in ('ativo','agendado')
              and pa.termina_em > pg_catalog.now()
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
    coalesce(pg.duracao_dias_contratada, pr.duracao_dias),
    t.inicio_em, coalesce(t.fuso_horario, 'America/Recife'),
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

commit;
