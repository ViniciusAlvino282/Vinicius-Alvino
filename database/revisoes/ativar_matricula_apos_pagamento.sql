-- REVISÃO DE CÓDIGO — NÃO EXECUTAR NO SUPABASE NESTA ETAPA.
-- Objetivo:
-- - Persistir no pagamento a duração contratada (snapshot).
-- - Não criar período de acesso na aprovação do pagamento.
-- - Enfileirar a confirmação mesmo quando o aluno já é membro.
-- - Criar o período somente após confirmação de presença no WhatsApp.
--
-- Este arquivo é uma proposta para revisão, não uma migration aplicada.
-- Não corrige nem altera registros históricos existentes.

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
  v_participacao_id uuid;
  v_status_participacao text;
  v_status_matricula text;
begin
  if new.status <> 'aprovado' or new.matricula_id is null then
    return new;
  end if;

  -- INSERT não possui OLD. Em UPDATE, só reprocessa quando o pagamento
  -- acabou de ser aprovado ou recebeu/alterou o vínculo da matrícula.
  if tg_op = 'UPDATE' then
    if old.status = 'aprovado'
       and old.matricula_id is not distinct from new.matricula_id then
      return new;
    end if;
  end if;

  update public.matriculas
     set status = 'ativa'
   where id = new.matricula_id
     and aluno_id = new.aluno_id
     and status in ('solicitada', 'suspensa');

  select m.status
    into v_status_matricula
  from public.matriculas m
  where m.id = new.matricula_id
    and m.aluno_id = new.aluno_id;

  if not found then
    raise exception
      'Matrícula % não encontrada para o aluno do pagamento %.',
      new.matricula_id, new.id;
  end if;

  -- Pagamento pode permanecer aprovado, mas não concede acesso quando
  -- a matrícula está cancelada, encerrada ou em qualquer estado inelegível.
  if v_status_matricula <> 'ativa' then
    return new;
  end if;

  select
    case
      when new.duracao_dias_contratada > 0
        then new.duracao_dias_contratada
      else pr.duracao_dias
    end
    into v_duracao
  from public.matriculas m
  join public.produtos pr on pr.id = m.produto_id
  where m.id = new.matricula_id
    and m.aluno_id = new.aluno_id;

  if v_duracao is null or v_duracao <= 0 then
      raise exception
        'Não foi possível determinar a duração positiva do acesso da matrícula %.',
        new.matricula_id;
    end if;

    -- Congela no pagamento a duração contratada usada nesta compra.
    -- O UPDATE recursivo não repete a regra: o status já era aprovado.
    if new.duracao_dias_contratada is distinct from v_duracao then
      update public.pagamentos
         set duracao_dias_contratada = v_duracao
       where id = new.id
         and duracao_dias_contratada is distinct from v_duracao;
    end if;

    for v_grupo in
      select g.id as grupo_id
      from public.matriculas m
      join public.turmas_grupos_whatsapp tgw
        on tgw.turma_id = m.turma_id
       and tgw.ativo = true
      join public.grupos_whatsapp g
        on g.id = tgw.grupo_whatsapp_id
       and g.ativo = true
      where m.id = new.matricula_id
        and m.aluno_id = new.aluno_id
    loop
      -- Cancela remoções ainda não iniciadas antes de adquirir o lock
      -- compartilhado. Operações já processando serão barradas na confirmação.
      update public.operacoes_grupo_whatsapp
         set status = 'cancelada',
             worker_id = null,
             lease_token = null,
             lease_expires_at = null,
             updated_at = pg_catalog.now(),
             ultimo_erro = 'Cancelada por nova concessão de acesso.'
       where aluno_id = new.aluno_id
         and grupo_id = v_grupo.grupo_id
         and acao = 'remover'
         and status in ('pendente', 'falha');

      -- Serializa concessões e remoções para o mesmo aluno/grupo.
      perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(
          new.aluno_id::text || ':' || v_grupo.grupo_id::text,
          0
        )
      );

      select pg.id, pg.status
        into v_participacao_id, v_status_participacao
      from public.participacoes_grupo pg
      where pg.aluno_id = new.aluno_id
        and pg.grupo_id = v_grupo.grupo_id
      order by pg.created_at desc, pg.id desc
      limit 1
      for update;

      if not found then
        insert into public.participacoes_grupo (
          aluno_id, grupo_id, status
        )
        values (
          new.aluno_id, v_grupo.grupo_id, 'pendente'
        )
        returning id, status
          into v_participacao_id, v_status_participacao;
      end if;

      -- Mantém 'removido' e 'remocao_pendente' até a confirmação do WhatsApp.
      -- Esses estados são a evidência histórica para classificar uma reinserção.

      -- O período não é criado nesta etapa. A confirmação da presença
      -- no WhatsApp é a etapa que concede o acesso ao grupo.
      -- Se o aluno já for membro, a operação reconcilia a presença sem
      -- repetir uma inclusão externa.
      if v_status_participacao in (
        'pendente', 'membro', 'removido', 'remocao_pendente'
      ) then
        insert into public.operacoes_grupo_whatsapp (
          pagamento_id, matricula_id, aluno_id, grupo_id, acao, status
        )
        select
          new.id, new.matricula_id, new.aluno_id,
          v_grupo.grupo_id, 'adicionar', 'pendente'
        where exists (
          select 1
          from public.grupos_whatsapp g
          where g.id = v_grupo.grupo_id
            and g.ativo = true
            and g.autorizado = true
            and g.disponivel_no_whatsapp = true
            and g.modo_operacao = 'operacao_controlada'
            and nullif(btrim(g.whatsapp_group_id), '') is not null
        )
        on conflict (pagamento_id, grupo_id, acao) do nothing;
      end if;
    end loop;

  return new;
end;
$function$;


create or replace function public.confirmar_inclusao_grupo_whatsapp(
  p_operacao_id uuid,
  p_worker_id uuid,
  p_lease_token uuid,
  p_id_externo text default null::text,
  p_resultado jsonb default '{}'::jsonb
)
returns table(
  operacao_id uuid,
  participacao_id uuid,
  periodo_acesso_id uuid,
  inicio_em timestamp with time zone,
  termina_em timestamp with time zone,
  status_periodo text,
  foi_reinsercao boolean
)
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_pg public.pagamentos%rowtype;
  v_m public.matriculas%rowtype;
  v_t public.turmas%rowtype;
  v_g public.grupos_whatsapp%rowtype;
  v_part public.participacoes_grupo%rowtype;
  v_periodo public.periodos_acesso%rowtype;
  v_duracao integer;
  v_participacao_id uuid;
  v_periodo_id uuid;
  v_inicio timestamptz;
  v_fim timestamptz;
  v_base_local date;
  v_hora_compra time;
  v_hora_fim time;
  v_fuso text;
  v_reinsercao boolean := false;
  v_status_periodo text;
begin
  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id
  for update;

  if not found then raise exception 'Operação não encontrada.'; end if;
  if v_op.status <> 'processando'
     or v_op.worker_id is distinct from p_worker_id
     or v_op.lease_token is distinct from p_lease_token
     or v_op.lease_expires_at <= pg_catalog.now() then
    raise exception 'Lease inválido, expirado ou pertencente a outro worker.';
  end if;
  if v_op.acao <> 'adicionar' then
    raise exception 'Esta confirmação atende somente operações de inclusão.';
  end if;
  if p_resultado is null then
    raise exception 'Resultado do WhatsApp deve ser um JSON válido.';
  end if;

  select * into v_pg
  from public.pagamentos
  where id = v_op.pagamento_id
    and aluno_id = v_op.aluno_id
    and matricula_id = v_op.matricula_id
    and status = 'aprovado'
  for update;

  if not found then
    raise exception 'Pagamento aprovado correspondente não encontrado.';
  end if;

  select * into v_m
  from public.matriculas
  where id = v_op.matricula_id
    and aluno_id = v_op.aluno_id
    and status = 'ativa';

  if not found then
    raise exception 'Matrícula ativa correspondente não encontrada.';
  end if;

  select * into v_t
  from public.turmas
  where id = v_m.turma_id;

  if not found then
    raise exception 'Turma da matrícula não encontrada.';
  end if;

  -- Compatibilidade com pagamentos antigos ou snapshots inválidos.
  -- A duração do produto só substitui um snapshot nulo, zero ou negativo.
  select
    case
      when v_pg.duracao_dias_contratada > 0
        then v_pg.duracao_dias_contratada
      else pr.duracao_dias
    end
    into v_duracao
  from public.produtos pr
  where pr.id = v_m.produto_id;

  if v_duracao is null or v_duracao <= 0 then
    raise exception
      'Duração contratada inválida no pagamento e no produto da matrícula.';
  end if;

  if v_pg.duracao_dias_contratada is distinct from v_duracao then
    update public.pagamentos
       set duracao_dias_contratada = v_duracao
     where id = v_pg.id
       and duracao_dias_contratada is distinct from v_duracao;
  end if;

  -- Revalida a autorização no momento da confirmação, não apenas na reivindicação.
  select * into v_g
  from public.grupos_whatsapp g
  where g.id = v_op.grupo_id
    and g.ativo = true
    and g.autorizado = true
    and g.disponivel_no_whatsapp = true
    and g.modo_operacao = 'operacao_controlada'
    and g.whatsapp_group_id like '%@g.us';

  if not found then
    raise exception
      'Grupo inativo, não autorizado, indisponível ou fora do modo controlado.';
  end if;

  if not exists (
    select 1
    from public.turmas_grupos_whatsapp tg
    where tg.turma_id = v_m.turma_id
      and tg.grupo_whatsapp_id = v_op.grupo_id
      and tg.ativo = true
  ) then
    raise exception
      'Grupo não está mais relacionado ativamente à turma da matrícula.';
  end if;

  -- Serializa a confirmação de inclusão com novas concessões e remoções.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(
      v_op.aluno_id::text || ':' || v_op.grupo_id::text,
      0
    )
  );

  v_fuso := v_t.fuso_horario;
  if not exists (
    select 1
    from pg_catalog.pg_timezone_names z
    where z.name = v_fuso
  ) then
    raise exception 'Fuso horário inválido configurado na turma.';
  end if;

  select * into v_part
  from public.participacoes_grupo
  where aluno_id = v_op.aluno_id
    and grupo_id = v_op.grupo_id
  order by created_at desc, id desc
  limit 1
  for update;

  -- A ausência antes da inclusão é normal em uma primeira entrada.
  -- Só é reinserção quando o histórico já indica saída/remoção ou
  -- quando a participação ainda consta como membro, mas o WhatsApp
  -- confirmou que ele estava ausente antes de uma nova inclusão.
  v_reinsercao := found and (
    v_part.status = 'removido'
    or v_part.saiu_em is not null
    or (
      v_part.status = 'remocao_pendente'
      and coalesce(
        (p_resultado->>'aluno_ausente_antes_da_inclusao')::boolean,
        false
      )
    )
    or (
      v_part.status = 'membro'
      and coalesce(
        (p_resultado->>'aluno_ausente_antes_da_inclusao')::boolean,
        false
      )
    )
  );

  if found then
    update public.participacoes_grupo
    set status = 'membro',
        entrou_em = coalesce(entrou_em, pg_catalog.now()),
        saiu_em = case when v_reinsercao then null else saiu_em end,
        reinserido_em = case
          when v_reinsercao then pg_catalog.now()
          else reinserido_em
        end
    where id = v_part.id
    returning id into v_participacao_id;
  else
    insert into public.participacoes_grupo (
      aluno_id, grupo_id, status, entrou_em
    )
    values (
      v_op.aluno_id, v_op.grupo_id, 'membro', pg_catalog.now()
    )
    returning id into v_participacao_id;
  end if;

  if exists (
    select 1
    from public.periodos_acesso
    where pagamento_id = v_op.pagamento_id
      and grupo_id = v_op.grupo_id
  ) then
    select * into v_periodo
    from public.periodos_acesso
    where pagamento_id = v_op.pagamento_id
      and grupo_id = v_op.grupo_id;

    v_periodo_id := v_periodo.id;
    v_inicio := v_periodo.inicio_em;
    v_fim := v_periodo.termina_em;
    v_status_periodo := v_periodo.status;
  else
    select * into v_periodo
    from public.periodos_acesso pa
    where pa.aluno_id = v_op.aluno_id
      and pa.grupo_id = v_op.grupo_id
      and pa.status in ('ativo','agendado')
      and pa.termina_em > v_pg.comprado_em
      and not v_reinsercao
    order by pa.termina_em desc
    limit 1
    for update;

    v_hora_compra := (v_pg.comprado_em at time zone v_fuso)::time;

    if found then
      -- Renovação: acrescenta os dias preservando o horário do término anterior.
      v_inicio := v_periodo.termina_em;
      v_base_local := (v_periodo.termina_em at time zone v_fuso)::date
        + v_duracao;
      v_hora_fim := (v_periodo.termina_em at time zone v_fuso)::time;
    elsif v_reinsercao then
      -- Reinserção: a contagem começa no instante efetivo da confirmação.
      v_inicio := pg_catalog.now();
      v_base_local := (v_inicio at time zone v_fuso)::date
        + v_duracao;
      v_hora_fim := (v_inicio at time zone v_fuso)::time;
    else
      if v_t.inicio_em is not null then
        v_inicio := v_t.inicio_em;
      elsif v_t.data_inicio is not null then
        v_inicio := v_t.data_inicio::timestamp at time zone v_fuso;
      else
        raise exception
          'Turma sem inicio_em ou data_inicio; não é possível calcular a validade.';
      end if;

      v_base_local := (v_inicio at time zone v_fuso)::date
        + v_duracao;
      -- Primeira concessão: mantém a regra atual baseada no horário da compra.
      v_hora_fim := v_hora_compra;
    end if;

    v_fim := (v_base_local + v_hora_fim) at time zone v_fuso;

    if v_fim <= v_inicio then
      raise exception
        'A data calculada de expiração não é posterior ao início do acesso.';
    end if;

    v_status_periodo := case
      when v_inicio > pg_catalog.now() then 'agendado'
      else 'ativo'
    end;

    insert into public.periodos_acesso (
      aluno_id, matricula_id, grupo_id, pagamento_id,
      inicio_em, termina_em, status, renovado_de
    )
    values (
      v_op.aluno_id, v_op.matricula_id, v_op.grupo_id, v_op.pagamento_id,
      v_inicio, v_fim, v_status_periodo,
      case when v_periodo.id is not null then v_periodo.id else null end
    )
    returning id into v_periodo_id;
  end if;

  update public.operacoes_grupo_whatsapp
  set status = 'concluida',
      concluido_em = pg_catalog.now(),
      id_externo = p_id_externo,
      resultado =
        (case
          when pg_catalog.jsonb_typeof(resultado) = 'object'
            then resultado
          else pg_catalog.jsonb_build_object('resultado_anterior', resultado)
        end)
        || pg_catalog.jsonb_build_object(
          'confirmacoes',
          (case
            when pg_catalog.jsonb_typeof(resultado->'confirmacoes') = 'array'
              then resultado->'confirmacoes'
            else '[]'::jsonb
          end) || pg_catalog.jsonb_build_array(
            pg_catalog.jsonb_build_object(
              'registrada_em', pg_catalog.now(),
              'id_externo', p_id_externo,
              'resultado', p_resultado,
              'foi_reinsercao', v_reinsercao,
              'participacao_id', v_participacao_id,
              'periodo_acesso_id', v_periodo_id,
              'inicio_em', v_inicio,
              'termina_em', v_fim,
              'status_periodo', v_status_periodo
            )
          )
        ),
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now(),
      ultimo_erro = null
  where id = v_op.id;

  return query
  select v_op.id, v_participacao_id, v_periodo_id,
    v_inicio, v_fim, v_status_periodo, v_reinsercao;
end;
$function$;


create or replace function public.confirmar_remocao_grupo_whatsapp(
  p_operacao_id uuid,
  p_worker_id uuid,
  p_lease_token uuid,
  p_id_externo text default null::text,
  p_resultado jsonb default '{}'::jsonb
)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_part public.participacoes_grupo%rowtype;
  v_grupo public.grupos_whatsapp%rowtype;
begin
  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id
  for update;

  if not found then
    raise exception 'Operação não encontrada.';
  end if;
  if v_op.acao <> 'remover' then
    raise exception 'Esta confirmação atende somente operações de remoção.';
  end if;
  if v_op.status <> 'processando'
     or v_op.worker_id is distinct from p_worker_id
     or v_op.lease_token is distinct from p_lease_token
     or v_op.lease_expires_at <= pg_catalog.now() then
    raise exception 'Lease inválido, expirado ou pertencente a outro worker.';
  end if;
  if p_resultado is null
     or coalesce(
       (p_resultado->>'membro_ausente_confirmado')::boolean,
       false
     ) is not true then
    raise exception
      'É necessária evidência explícita de que o participante está ausente.';
  end if;

  -- Serializa a confirmação de remoção com novas concessões e inclusões.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(
      v_op.aluno_id::text || ':' || v_op.grupo_id::text,
      0
    )
  );

  -- A tabela mantém histórico; a operação deve atualizar somente
  -- a participação mais recente do aluno neste grupo.
  select * into v_part
  from public.participacoes_grupo
  where aluno_id = v_op.aluno_id
    and grupo_id = v_op.grupo_id
  order by created_at desc, id desc
  limit 1
  for update;

  if not found or v_part.status <> 'remocao_pendente' then
    raise exception 'Participação mais recente não está aguardando remoção.';
  end if;

  select * into v_grupo
  from public.grupos_whatsapp g
  where g.id = v_op.grupo_id
    and g.ativo = true
    and g.autorizado = true
    and g.disponivel_no_whatsapp = true
    and g.modo_operacao = 'operacao_controlada'
    and right(g.whatsapp_group_id, 5) = '@g.us';

  if not found then
    raise exception
      'Grupo inativo, não autorizado, indisponível ou fora do modo controlado.';
  end if;

  if exists (
    select 1
    from public.periodos_acesso pa
    where pa.aluno_id = v_op.aluno_id
      and pa.grupo_id = v_op.grupo_id
      and pa.status in ('ativo','agendado')
      and pa.termina_em > pg_catalog.now()
  ) then
    raise exception 'O aluno possui acesso vigente; remoção bloqueada.';
  end if;

  -- Uma concessão aprovada e posterior à remoção também bloqueia a conclusão,
  -- mesmo antes de o worker de inclusão confirmar a presença e criar o período.
  if exists (
    select 1
    from public.operacoes_grupo_whatsapp op_adicionar
    join public.pagamentos pg
      on pg.id = op_adicionar.pagamento_id
     and pg.status = 'aprovado'
    join public.matriculas m
      on m.id = op_adicionar.matricula_id
     and m.aluno_id = op_adicionar.aluno_id
     and m.status = 'ativa'
    where op_adicionar.aluno_id = v_op.aluno_id
      and op_adicionar.grupo_id = v_op.grupo_id
      and op_adicionar.acao = 'adicionar'
      and op_adicionar.created_at > v_op.created_at
      and op_adicionar.status <> 'cancelada'
      and exists (
        select 1
        from public.turmas_grupos_whatsapp tg
        where tg.turma_id = m.turma_id
          and tg.grupo_whatsapp_id = v_op.grupo_id
          and tg.ativo = true
      )
  ) then
    raise exception
      'Existe uma nova concessão de acesso posterior à remoção; remoção bloqueada.';
  end if;

  update public.participacoes_grupo
  set status = 'removido',
      saiu_em = coalesce(saiu_em, pg_catalog.now())
  where id = v_part.id;

  update public.operacoes_grupo_whatsapp
  set status = 'concluida',
      concluido_em = pg_catalog.now(),
      id_externo = p_id_externo,
      resultado =
        (case
          when pg_catalog.jsonb_typeof(resultado) = 'object'
            then resultado
          else pg_catalog.jsonb_build_object('resultado_anterior', resultado)
        end)
        || pg_catalog.jsonb_build_object(
          'confirmacoes',
          (case
            when pg_catalog.jsonb_typeof(resultado->'confirmacoes') = 'array'
              then resultado->'confirmacoes'
            else '[]'::jsonb
          end) || pg_catalog.jsonb_build_array(
            pg_catalog.jsonb_build_object(
              'registrada_em', pg_catalog.now(),
              'id_externo', p_id_externo,
              'resultado', p_resultado,
              'participacao_id', v_part.id,
              'status_participacao', 'removido'
            )
          )
        ),
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now(),
      ultimo_erro = null
  where id = v_op.id;

  return true;
end;
$function$;


-- Restringe a execução direta das funções privilegiadas ao service_role.
-- A função de trigger continua sendo invocada pelo trigger já instalado.
revoke all on function public.ativar_matricula_apos_pagamento()
  from public, anon, authenticated;
grant execute on function public.ativar_matricula_apos_pagamento()
  to service_role;

revoke all on function public.confirmar_inclusao_grupo_whatsapp(uuid, uuid, uuid, text, jsonb)
  from public, anon, authenticated;
grant execute on function public.confirmar_inclusao_grupo_whatsapp(uuid, uuid, uuid, text, jsonb)
  to service_role;

revoke all on function public.confirmar_remocao_grupo_whatsapp(uuid, uuid, uuid, text, jsonb)
  from public, anon, authenticated;
grant execute on function public.confirmar_remocao_grupo_whatsapp(uuid, uuid, uuid, text, jsonb)
  to service_role;

commit;
