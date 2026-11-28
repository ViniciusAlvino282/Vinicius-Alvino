begin;

create or replace function public.ativar_matricula_apos_pagamento()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_grupo record;
  v_duracao integer;
  v_status_matricula text;
  v_periodo public.periodos_acesso%rowtype;
  v_produto public.produtos%rowtype;
  v_referencia jsonb;
  v_config record;
  v_inicio timestamptz;
  v_local timestamp;
  v_variacao_fuso interval;
begin
  if new.status <> 'aprovado' then
    return new;
  end if;

  if tg_op = 'UPDATE'
     and old.status = 'aprovado'
     and old.matricula_id is not distinct from new.matricula_id then
    return new;
  end if;

  if new.matricula_id is not null then
    update public.matriculas
       set status = 'ativa'
     where id = new.matricula_id and execucao_integracao_id is not distinct from new.execucao_integracao_id
       and aluno_id = new.aluno_id
       and status in ('solicitada', 'suspensa');

    select m.status into v_status_matricula
    from public.matriculas m
    where m.id = new.matricula_id and m.execucao_integracao_id is not distinct from new.execucao_integracao_id
      and m.aluno_id = new.aluno_id;

    if not found then
      raise exception 'Matricula % nao encontrada para o pagamento %.', new.matricula_id, new.id;
    end if;

    if v_status_matricula <> 'ativa' then
      return new;
    end if;

    select coalesce(nullif(new.duracao_dias_contratada, 0), pr.duracao_dias)
      into v_duracao
    from public.matriculas m
    join public.produtos pr on pr.id = coalesce(m.produto_id, new.produto_id)
      and pr.execucao_integracao_id is not distinct from new.execucao_integracao_id
    where m.id = new.matricula_id and m.execucao_integracao_id is not distinct from new.execucao_integracao_id and m.aluno_id = new.aluno_id;

    if v_duracao is null or v_duracao <= 0 then
      raise exception 'Duracao contratada invalida para a matricula %.', new.matricula_id;
    end if;

    if new.duracao_dias_contratada is distinct from v_duracao then
      update public.pagamentos
         set duracao_dias_contratada = v_duracao
       where id = new.id and execucao_integracao_id is not distinct from new.execucao_integracao_id
         and duracao_dias_contratada is distinct from v_duracao;
    end if;

    for v_grupo in
      select g.id as grupo_id
      from public.matriculas m
      join public.turmas_grupos_whatsapp tg
        on tg.turma_id = m.turma_id and tg.ativo = true
        and tg.execucao_integracao_id is not distinct from new.execucao_integracao_id
      join public.grupos_whatsapp g
        on g.id = tg.grupo_whatsapp_id and g.ativo = true
        and g.execucao_integracao_id is not distinct from new.execucao_integracao_id
      where m.id = new.matricula_id and m.execucao_integracao_id is not distinct from new.execucao_integracao_id and m.aluno_id = new.aluno_id
    loop
      perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(new.aluno_id::text || ':' || v_grupo.grupo_id::text, 0)
      );

      update public.operacoes_grupo_whatsapp
      set status = 'cancelada',
          worker_id = null, lease_token = null, lease_expires_at = null,
          updated_at = pg_catalog.now(),
          ultimo_erro = 'Cancelada por nova concessao de acesso.'
      where aluno_id = new.aluno_id and grupo_id = v_grupo.grupo_id
        and execucao_integracao_id is not distinct from new.execucao_integracao_id
        and acao = 'remover' and status in ('pendente','falha');

      insert into public.participacoes_grupo(aluno_id, grupo_id, status, execucao_integracao_id)
      select new.aluno_id, v_grupo.grupo_id, 'pendente', new.execucao_integracao_id
      where not exists (
        select 1 from public.participacoes_grupo p
        where p.aluno_id = new.aluno_id and p.grupo_id = v_grupo.grupo_id
          and p.execucao_integracao_id is not distinct from new.execucao_integracao_id
      );

      insert into public.operacoes_grupo_whatsapp(
        pagamento_id, matricula_id, aluno_id, grupo_id, acao, status, tipo_concessao, execucao_integracao_id
      )
      select new.id, new.matricula_id, new.aluno_id, v_grupo.grupo_id,
             'adicionar', 'pendente', 'primeira_concessao', new.execucao_integracao_id
      where exists (
        select 1 from public.grupos_whatsapp g
        where g.execucao_integracao_id is not distinct from new.execucao_integracao_id and g.id = v_grupo.grupo_id and g.ativo = true and g.autorizado = true
          and g.disponivel_no_whatsapp = true
          and g.modo_operacao = 'operacao_controlada'
          and right(g.whatsapp_group_id, 5) = '@g.us'
      )
      on conflict (pagamento_id, grupo_id, acao) do nothing;
    end loop;

    return new;
  end if;

  if new.grupo_id is null then return new; end if;
  select * into v_produto from public.produtos
  where id = new.produto_id and tipo = 'periodo_acesso'
    and execucao_integracao_id is not distinct from new.execucao_integracao_id;
  if not found then return new; end if;

  select count(*) as vinculos, min(t.inicio_em) as inicio, min(t.fuso_horario) as fuso
    into v_config
  from public.turmas_grupos_whatsapp tg
  join public.turmas t on t.id = tg.turma_id
  where tg.ativo and tg.grupo_whatsapp_id = new.grupo_id
    and tg.execucao_integracao_id is not distinct from new.execucao_integracao_id
    and t.execucao_integracao_id is not distinct from new.execucao_integracao_id
    and (v_produto.turma_id is null or v_produto.turma_id = t.id)
    and (v_produto.curso_id is null or v_produto.curso_id = t.curso_id);
  if v_config.vinculos = 0 then return new; end if;

  v_duracao := coalesce(
    nullif(new.duracao_dias_contratada, 0),
    v_produto.duracao_dias
  );

  if v_duracao is null or v_duracao <= 0 then
    raise exception 'Duracao contratada invalida para renovacao do pagamento %.', new.id;
  end if;

  if new.duracao_dias_contratada is distinct from v_duracao then
    update public.pagamentos
       set duracao_dias_contratada = v_duracao
     where id = new.id and execucao_integracao_id is not distinct from new.execucao_integracao_id
       and duracao_dias_contratada is distinct from v_duracao;
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(new.aluno_id::text || ':' || new.grupo_id::text, 0)
  );

  select pa.* into v_periodo from public.periodos_acesso pa
  where pa.aluno_id = new.aluno_id and pa.grupo_id = new.grupo_id
      and pa.execucao_integracao_id is not distinct from new.execucao_integracao_id
    and pa.status in ('ativo','agendado','vencido')
    and pa.created_at <= new.comprado_em
    and pa.inicio_em <= new.comprado_em and pa.termina_em > new.comprado_em
  order by pa.termina_em desc,pa.created_at desc,pa.id desc limit 1
  for update;

  if v_config.vinculos <> 1 or not exists (
    select 1 from pg_catalog.pg_timezone_names where name = v_config.fuso
  ) or (v_periodo.id is null and v_config.inicio is null) then
    v_referencia := '{"motivo":"configuracao_oficial_ausente_ou_ambigua"}';
  elsif exists (
    select 1 from public.periodos_acesso pa
    where pa.aluno_id = new.aluno_id and pa.grupo_id = new.grupo_id
      and pa.execucao_integracao_id is not distinct from new.execucao_integracao_id
      and pa.status = 'cancelado' and pa.created_at <= new.comprado_em
      and pa.inicio_em <= new.comprado_em and pa.termina_em > new.comprado_em
  ) then
    v_referencia := '{"motivo":"historico_da_compra_incompleto"}';
  else
    if v_periodo.id is not null then
      v_inicio := v_periodo.termina_em;
    else
      v_local := (new.comprado_em at time zone v_config.fuso)::date
               + (v_config.inicio at time zone v_config.fuso)::time;
      v_inicio := v_local at time zone v_config.fuso;
    end if;
    v_referencia := pg_catalog.jsonb_build_object(
      'modo',case when v_periodo.id is null then 'sem_base' else 'com_base' end,
      'inicio',v_inicio,'fuso',v_config.fuso,'dias',v_duracao
    );
    if v_periodo.id is null then
      if (v_inicio at time zone v_config.fuso) is distinct from v_local then
        v_referencia := v_referencia || '{"motivo":"horario_local_inexistente"}'::jsonb;
      else
        -- Detecta offset duplicado na transi??o local, inclusive de meia hora.
        v_variacao_fuso :=
          ((v_inicio + interval '24 hours') at time zone v_config.fuso)
          - ((v_inicio - interval '24 hours') at time zone v_config.fuso)
          - interval '48 hours';
        if v_variacao_fuso <> interval '0'
           and (((v_inicio + v_variacao_fuso) at time zone v_config.fuso) = v_local
             or ((v_inicio - v_variacao_fuso) at time zone v_config.fuso) = v_local) then
          v_referencia := v_referencia || '{"motivo":"horario_local_ambiguo"}'::jsonb;
        end if;
      end if;
    end if;
  end if;
  v_referencia := v_referencia || pg_catalog.jsonb_build_object('comprado_em',new.comprado_em);
  insert into public.operacoes_grupo_whatsapp(
    pagamento_id, aluno_id, grupo_id, acao, status, tipo_concessao, execucao_integracao_id, periodo_base_id,
    renovacao_referencia, agendada_para, ultimo_erro, resultado
  )
  select new.id, new.aluno_id, new.grupo_id, 'adicionar','pendente','renovacao',new.execucao_integracao_id,v_periodo.id,
    v_referencia,case when v_referencia ? 'motivo' then 'infinity'::timestamptz else pg_catalog.now() end,
    v_referencia->>'motivo',case when v_referencia ? 'motivo' then pg_catalog.jsonb_build_object(
      'analise_administrativa',pg_catalog.jsonb_build_object('motivo',v_referencia->>'motivo','registrado_em',pg_catalog.clock_timestamp()))
      else '{}'::jsonb end
  from public.grupos_whatsapp g
  where g.execucao_integracao_id is not distinct from new.execucao_integracao_id and g.id = new.grupo_id and g.ativo and g.autorizado and g.disponivel_no_whatsapp
    and g.modo_operacao = 'operacao_controlada' and pg_catalog.right(g.whatsapp_group_id,5) = '@g.us'
  on conflict (pagamento_id,grupo_id,acao) do nothing;

  return new;
end;
$function$;

create or replace function public.registrar_conflito_pagamento_whatsapp()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.acao <> 'adicionar' or new.status <> 'pendente' or new.pagamento_id is null
    or not exists(select 1 from public.pagamentos p where p.id=new.pagamento_id and p.status='aprovado'
      and p.execucao_integracao_id is not distinct from new.execucao_integracao_id) then
    return new;
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(new.aluno_id::text||':'||new.grupo_id::text,0));

  update public.operacoes_grupo_whatsapp o set
    status='cancelada',worker_id=null,lease_token=null,lease_expires_at=null,
    mutacao_revogada_em=clock_timestamp(),mutacao_pagamento_conflitante=new.pagamento_id,
    ultimo_erro='Autorizacao de remocao revogada por pagamento antes do inicio.',
    resultado=coalesce(o.resultado,'{}') || jsonb_build_object('revogacao_mutacao',
      jsonb_build_object('pagamento_id',new.pagamento_id,'em',clock_timestamp())),
    updated_at=clock_timestamp()
  where o.aluno_id=new.aluno_id and o.grupo_id=new.grupo_id and o.acao='remover'
    and o.execucao_integracao_id is not distinct from new.execucao_integracao_id
    and o.status='processando' and o.mutacao_autorizada_em is not null
    and o.mutacao_inicio_em is null and o.mutacao_revogada_em is null;

  update public.operacoes_grupo_whatsapp o set
    mutacao_pagamento_conflitante=coalesce(o.mutacao_pagamento_conflitante,new.pagamento_id),
    resultado=coalesce(o.resultado,'{}') || jsonb_build_object('conflitos_mutacao',
      coalesce(o.resultado->'conflitos_mutacao','[]') ||
      jsonb_build_array(jsonb_build_object('pagamento_id',new.pagamento_id,'em',clock_timestamp()))),
    updated_at=clock_timestamp()
  where o.aluno_id=new.aluno_id and o.grupo_id=new.grupo_id and o.acao='remover'
    and o.execucao_integracao_id is not distinct from new.execucao_integracao_id
    and o.status in ('processando','indeterminada') and o.mutacao_inicio_em is not null
    and o.mutacao_reconciliada_em is null;
  return new;
end $$;

commit;
