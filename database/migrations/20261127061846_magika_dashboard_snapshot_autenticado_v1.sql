
create or replace function magika_private.crm_dashboard_snapshot()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_perfil text;
  v_resultado jsonb;
begin
  if auth.uid() is null then
    raise exception 'Acesso negado' using errcode='42501';
  end if;
  v_perfil := magika_private.perfil();
  if coalesce(v_perfil, '') not in ('administrador', 'operador') then
    raise exception 'Acesso negado' using errcode='42501';
  end if;

  select jsonb_build_object(
    'perfil', v_perfil,
    'dashboard', jsonb_build_array(jsonb_build_object(
      'alunos',(select count(*) from public.alunos),
      'cursos',(select count(*) from public.cursos where ativo=true),
      'turmas',(select count(*) from public.turmas),
      'matriculas',(select count(*) from public.matriculas),
      'pagamentos_pendentes',(select count(*) from public.vw_pagamentos_pendentes),
      'matriculas_solicitadas',(select count(*) from public.vw_matriculas_solicitadas),
      'acessos_proximos_vencimento',(select count(*) from public.vw_acessos_proximos_vencimento),
      'acessos_vencidos',(select count(*) from public.vw_acessos_vencidos),
      'remocoes_pendentes',(select count(*) from public.vw_remocoes_pendentes),
      'notificacoes_pendentes',(select count(*) from public.vw_notificacoes_pendentes)
    )),
    'courses',(
      select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)
      from (
        select c.id,c.nome,c.descricao,c.formato,c.ativo,count(distinct t.id)::int as quantidade_turmas
        from public.cursos c
        left join public.turmas t on t.curso_id=c.id
        group by c.id,c.nome,c.descricao,c.formato,c.ativo
        order by c.nome limit 200
      ) x
    ),
    'students',case when v_perfil='administrador' then (
      select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from (
        select a.id,a.nome,a.email,a.telefone,c.nome as curso,t.nome as turma,
          coalesce(pa.status,m.status,'sem_status') as status,pa.termina_em
        from public.alunos a
        left join lateral (
          select m.* from public.matriculas m
          where m.aluno_id=a.id order by m.created_at desc limit 1
        ) m on true
        left join public.cursos c on c.id=m.curso_id
        left join public.turmas t on t.id=m.turma_id
        left join lateral (
          select p.* from public.periodos_acesso p
          where p.aluno_id=a.id order by p.termina_em desc nulls last limit 1
        ) pa on true
        order by a.nome limit 200
      ) x
    ) else '[]'::jsonb end,
    'access',case when v_perfil='administrador' then (
      select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb)
      from (select periodo_acesso_id,aluno_id,aluno,telefone,grupo_id,grupo,termina_em,status_periodo,status_participacao
            from public.vw_acessos_vencidos order by termina_em limit 200) x
    ) else '[]'::jsonb end,
    'accessUpcoming',case when v_perfil='administrador' then (
      select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb)
      from (select periodo_acesso_id,aluno_id,aluno,telefone,grupo_id,grupo,inicio_em,termina_em,dias_para_vencer
            from public.vw_acessos_proximos_vencimento order by termina_em limit 200) x
    ) else '[]'::jsonb end,
    'payments',case when v_perfil='administrador' then (
      select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb)
      from (select pagamento_id,aluno_id,aluno,produto,valor,moeda,provedor,registrado_em
            from public.vw_pagamentos_pendentes order by registrado_em desc limit 200) x
    ) else '[]'::jsonb end,
    'groups',case when v_perfil='administrador' then (
      select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb)
      from (select g.id,g.nome,g.ativo,g.autorizado,g.disponivel_no_whatsapp,g.modo_operacao,t.nome as turma
            from public.grupos_whatsapp g left join public.turmas t on t.id=g.turma_id
            order by g.nome limit 200) x
    ) else '[]'::jsonb end,
    'notifications',case when v_perfil='administrador' then (
      select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb)
      from (select id,aluno_id,aluno,grupo_id,grupo,periodo_acesso_id,tipo,canal,status,agendada_para,tentativas
            from public.vw_notificacoes_pendentes order by agendada_para limit 200) x
    ) else '[]'::jsonb end,
    'operations',case when v_perfil='administrador' then (
      select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb)
      from (select participacao_id,aluno_id,aluno,telefone,grupo_id,grupo,entrou_em,status_participacao
            from public.vw_remocoes_pendentes order by entrou_em limit 200) x
    ) else '[]'::jsonb end
  ) into v_resultado;
  return v_resultado;
end
$fn$;

create or replace function public.crm_dashboard_snapshot()
returns jsonb
language sql
security invoker
set search_path = ''
as $fn$
  select magika_private.crm_dashboard_snapshot()
$fn$;

revoke all on function magika_private.crm_dashboard_snapshot() from public, anon, service_role;
revoke all on function public.crm_dashboard_snapshot() from public, anon, service_role;
grant execute on function magika_private.crm_dashboard_snapshot() to authenticated;
grant execute on function public.crm_dashboard_snapshot() to authenticated;

