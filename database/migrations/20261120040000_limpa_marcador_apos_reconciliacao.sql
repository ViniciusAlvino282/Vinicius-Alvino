-- Uma reconciliacao conclusiva autoriza nova tentativa; limpa marcador da tentativa anterior.
begin;
CREATE OR REPLACE FUNCTION public.reconciliar_operacao_grupo_whatsapp(p_operacao_id uuid, p_membro_encontrado boolean, p_resultado_consulta jsonb DEFAULT '{}'::jsonb, p_observacao text DEFAULT NULL::text)
 RETURNS TABLE(operacao_id uuid, status_final text, participacao_id uuid, periodo_acesso_id uuid, inicio_em timestamp with time zone, termina_em timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_worker uuid := pg_catalog.gen_random_uuid();
  v_token uuid := pg_catalog.gen_random_uuid();
  v_confirmacao record;
  v_historico jsonb;
  v_evento jsonb;
  v_resultado jsonb;
  v_elegivel boolean := false;
begin
  if p_membro_encontrado is null then
    raise exception 'Informe explicitamente se o aluno foi encontrado no grupo.';
  end if;

  if p_resultado_consulta is null
     or pg_catalog.jsonb_typeof(p_resultado_consulta) <> 'object'
     or (p_resultado_consulta->'consulta_conclusiva') is distinct from 'true'::jsonb
     or (p_resultado_consulta->'membro_encontrado')
          is distinct from pg_catalog.to_jsonb(p_membro_encontrado) then
    raise exception 'Reconciliação exige consulta conclusiva e resultado coerente com a presença informada.';
  end if;

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id;

  if not found or v_op.acao <> 'adicionar' then
    raise exception 'Operação de inclusão não encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_op.aluno_id::text || ':' || v_op.grupo_id::text, 0)
  );

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id
  for update;

  if not found
     or v_op.acao <> 'adicionar'
     or v_op.status <> 'indeterminada' then
    raise exception 'Somente inclusões indeterminadas podem ser reconciliadas.';
  end if;

  v_historico := case
    when pg_catalog.jsonb_typeof(v_op.resultado->'reconciliacoes') = 'array'
      then v_op.resultado->'reconciliacoes'
    else '[]'::jsonb
  end;

  v_evento := pg_catalog.jsonb_build_object(
    'registrada_em', pg_catalog.now(),
    'membro_encontrado', p_membro_encontrado,
    'consulta', p_resultado_consulta,
    'observacao', p_observacao
  );

  v_resultado := coalesce(v_op.resultado, '{}'::jsonb)
    || pg_catalog.jsonb_build_object(
      'reconciliacoes',
      v_historico || pg_catalog.jsonb_build_array(v_evento)
    );

  if p_membro_encontrado = false then
    if v_op.tipo_concessao = 'primeira_concessao' then
      select exists (
        select 1
        from public.pagamentos pg
        join public.matriculas m
          on m.id = v_op.matricula_id
         and m.aluno_id = v_op.aluno_id
         and m.status = 'ativa'
        join public.turmas t on t.id = m.turma_id
        join public.produtos pr
          on pr.id = coalesce(m.produto_id, pg.produto_id)
        join public.turmas_grupos_whatsapp tg
          on tg.turma_id = m.turma_id
         and tg.grupo_whatsapp_id = v_op.grupo_id
         and tg.ativo = true
        where pg.id = v_op.pagamento_id
          and pg.aluno_id = v_op.aluno_id
          and pg.matricula_id = v_op.matricula_id
          and pg.status = 'aprovado'
          and t.inicio_em is not null
          and coalesce(nullif(pg.duracao_dias_contratada, 0), pr.duracao_dias) > 0
          and exists (
            select 1 from pg_catalog.pg_timezone_names z
            where z.name = t.fuso_horario
          )
          and (
            ((t.inicio_em at time zone t.fuso_horario)
              + pg_catalog.make_interval(
                  days => coalesce(nullif(pg.duracao_dias_contratada, 0), pr.duracao_dias)
                ))
            at time zone t.fuso_horario
          ) > pg_catalog.now()
      ) into v_elegivel;

    elsif v_op.tipo_concessao = 'renovacao' then
      select exists (
        select 1
        from public.pagamentos pg
        join public.produtos pr
          on pr.id = pg.produto_id
         and pr.tipo = 'periodo_acesso'
         and pr.ativo = true
        join public.periodos_acesso pa
          on pa.id = v_op.periodo_base_id
         and pa.aluno_id = v_op.aluno_id
         and pa.grupo_id = v_op.grupo_id
        where pg.id = v_op.pagamento_id
          and pg.aluno_id = v_op.aluno_id
          and pg.status = 'aprovado'
          and pg.matricula_id is null
          and coalesce(nullif(pg.duracao_dias_contratada, 0), pr.duracao_dias) > 0
          and pa.status in ('ativo', 'agendado')
          and pa.termina_em > pg_catalog.now()
      ) into v_elegivel;

    elsif v_op.tipo_concessao = 'reinsercao' then
      select exists (
        select 1
        from public.periodos_acesso pa
        where pa.id = v_op.periodo_origem_id
          and pa.aluno_id = v_op.aluno_id
          and pa.grupo_id = v_op.grupo_id
          and pa.status in ('ativo', 'agendado')
          and pa.termina_em > pg_catalog.now()
      ) into v_elegivel;
    end if;

    if v_elegivel then
      update public.operacoes_grupo_whatsapp
      set status = 'pendente',
          agendada_para = pg_catalog.now(),
          worker_id = null,
          lease_token = null,
          lease_expires_at = null,
          chamada_externa_iniciada_em = null,
          ultimo_erro = left(coalesce(
            p_observacao,
            'Reconciliação conclusiva confirmou ausência; operação liberada para nova tentativa.'
          ), 2000),
          resultado = v_resultado,
          updated_at = pg_catalog.now()
      where id = v_op.id;

      return query
      select v_op.id, 'pendente'::text,
             null::uuid, null::uuid, null::timestamptz, null::timestamptz;
      return;
    end if;

    update public.operacoes_grupo_whatsapp
    set status = 'cancelada',
        worker_id = null,
        lease_token = null,
        lease_expires_at = null,
        ultimo_erro = left(coalesce(
          p_observacao,
          'Reconciliação confirmou ausência, mas a concessão não é mais elegível.'
        ), 2000),
        resultado = v_resultado,
        updated_at = pg_catalog.now()
    where id = v_op.id;

    return query
    select v_op.id, 'cancelada'::text,
           null::uuid, null::uuid, null::timestamptz, null::timestamptz;
    return;
  end if;

  -- O aluno já está no grupo: confirma a concessão sem repetir a mutação externa.
  update public.operacoes_grupo_whatsapp
  set status = 'processando',
      worker_id = v_worker,
      lease_token = v_token,
      lease_expires_at = pg_catalog.now() + interval '2 minutes',
      iniciado_em = pg_catalog.now(),
      resultado = v_resultado,
      ultimo_erro = null,
      updated_at = pg_catalog.now()
  where id = v_op.id;

  select * into v_confirmacao
  from public.confirmar_inclusao_grupo_whatsapp(
    v_op.id,
    v_worker,
    v_token,
    null,
    v_resultado || pg_catalog.jsonb_build_object(
      'reconciliacao', true,
      'consulta_conclusiva', true,
      'consulta_whatsapp_confirmada', true,
      'membro_encontrado', true,
      'membro_ja_estava_no_grupo', true
    )
  );

  return query
  select v_op.id, 'concluida'::text,
         v_confirmacao.participacao_id,
         v_confirmacao.periodo_acesso_id,
         v_confirmacao.inicio_em,
         v_confirmacao.termina_em;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.reconciliar_remocao_grupo_whatsapp(p_operacao_id uuid, p_membro_encontrado boolean, p_resultado_consulta jsonb DEFAULT '{}'::jsonb, p_observacao text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_worker uuid := pg_catalog.gen_random_uuid();
  v_token uuid := pg_catalog.gen_random_uuid();
  v_bloqueio_concessao boolean;
  v_acesso_vigente boolean;
  v_resultado jsonb;
  v_historico jsonb;
  v_evento jsonb;
begin
  if p_membro_encontrado is null then
    raise exception 'Informe explicitamente se o aluno foi encontrado no grupo.';
  end if;
  if p_resultado_consulta is null
     or pg_catalog.jsonb_typeof(p_resultado_consulta) <> 'object'
     or coalesce((p_resultado_consulta->>'consulta_conclusiva')::boolean, false) is not true then
    raise exception 'A reconciliacao exige uma consulta conclusiva de participantes.';
  end if;

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id;

  if not found or v_op.acao <> 'remover' then
    raise exception 'Operação de remoção não encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_op.aluno_id::text || ':' || v_op.grupo_id::text, 0)
  );

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id
  for update;

  if not found or v_op.acao <> 'remover' or v_op.status <> 'indeterminada' then
    raise exception 'Somente operações de remoção indeterminadas podem ser reconciliadas.';
  end if;

  v_resultado := case
    when pg_catalog.jsonb_typeof(v_op.resultado) = 'object' then v_op.resultado
    else pg_catalog.jsonb_build_object('resultado_anterior', v_op.resultado)
  end;
  v_historico := case
    when pg_catalog.jsonb_typeof(v_resultado->'reconciliacoes') = 'array'
      then v_resultado->'reconciliacoes'
    else '[]'::jsonb
  end;
  v_evento := pg_catalog.jsonb_build_object(
    'registrada_em', pg_catalog.now(),
    'membro_encontrado', p_membro_encontrado,
    'consulta', p_resultado_consulta,
    'observacao', p_observacao
  );
  v_resultado := v_resultado || pg_catalog.jsonb_build_object(
    'reconciliacoes', v_historico || pg_catalog.jsonb_build_array(v_evento)
  );

  select exists (
    select 1 from public.periodos_acesso pa
    where pa.aluno_id = v_op.aluno_id
      and pa.grupo_id = v_op.grupo_id
      and pa.status in ('ativo','agendado')
      and pa.termina_em > pg_catalog.now()
  ) into v_acesso_vigente;

  select exists (
    select 1 from public.operacoes_grupo_whatsapp addop
    where addop.aluno_id = v_op.aluno_id
      and addop.grupo_id = v_op.grupo_id
      and addop.acao = 'adicionar'
      and addop.status in ('pendente','processando','falha','indeterminada')
  ) into v_bloqueio_concessao;

  if v_acesso_vigente or v_bloqueio_concessao then
    update public.operacoes_grupo_whatsapp
    set status = 'cancelada',
        ultimo_erro = left(coalesce(p_observacao,
          'Remoção cancelada durante reconciliação: existe acesso ou concessão pendente.'), 2000),
        resultado = v_resultado,
        worker_id = null,
        lease_token = null,
        lease_expires_at = null,
        updated_at = pg_catalog.now()
    where id = v_op.id;

    update public.participacoes_grupo
    set status = case
          when p_membro_encontrado then 'membro'
          else 'pendente'
        end,
        saiu_em = case
          when p_membro_encontrado then null
          else coalesce(saiu_em, pg_catalog.now())
        end
    where id = (
      select part.id
      from public.participacoes_grupo part
      where part.aluno_id = v_op.aluno_id
        and part.grupo_id = v_op.grupo_id
      order by part.created_at desc, part.id desc
      limit 1
    )
      and status = 'remocao_pendente';

    return 'cancelada';
  end if;

  if p_membro_encontrado then
    update public.operacoes_grupo_whatsapp
    set status = 'pendente',
        agendada_para = pg_catalog.now(),
        ultimo_erro = left(coalesce(p_observacao,
          'Reconciliação: participante ainda está no grupo; remoção pode ser tentada novamente.'), 2000),
        resultado = v_resultado,
        worker_id = null,
        lease_token = null,
        lease_expires_at = null,
          chamada_externa_iniciada_em = null,
        updated_at = pg_catalog.now()
    where id = v_op.id;
    return 'pendente';
  end if;

  update public.operacoes_grupo_whatsapp
  set status = 'processando',
      worker_id = v_worker,
      lease_token = v_token,
      lease_expires_at = pg_catalog.now() + interval '2 minutes',
      iniciado_em = pg_catalog.now(),
      resultado = v_resultado,
      ultimo_erro = null,
      updated_at = pg_catalog.now()
  where id = v_op.id;

  perform public.confirmar_remocao_grupo_whatsapp(
    v_op.id, v_worker, v_token, null,
    v_resultado || pg_catalog.jsonb_build_object(
      'membro_ausente_confirmado', true,
      'reconciliacao', true
    )
  );

  return 'concluida';
end;
$function$
;
commit;
