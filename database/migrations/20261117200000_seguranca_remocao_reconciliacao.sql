-- Proteção transacional de remoções e reconciliação.
-- Depende das migrations de concessão e confirmação.
-- Não executar automaticamente; validar em homologação.

begin;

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
  v_resultado jsonb;
  v_confirmacoes jsonb;
begin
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

  if not found or v_op.acao <> 'remover' then
    raise exception 'Operação de remoção não encontrada.';
  end if;

  if v_op.status <> 'processando'
     or v_op.worker_id is distinct from p_worker_id
     or v_op.lease_token is distinct from p_lease_token
     or v_op.lease_expires_at is null
     or v_op.lease_expires_at <= pg_catalog.now() then
    raise exception 'Lease inválido, expirado ou pertencente a outro worker.';
  end if;

  if p_resultado is null
     or pg_catalog.jsonb_typeof(p_resultado) <> 'object'
     or coalesce((p_resultado->>'membro_ausente_confirmado')::boolean, false) is not true then
    raise exception 'É necessária evidência explícita de ausência do participante no WhatsApp.';
  end if;

  -- O lock aluno/grupo já foi adquirido antes do row-lock da operação.

  if exists (
    select 1
    from public.operacoes_grupo_whatsapp op
    where op.aluno_id = v_op.aluno_id
      and op.grupo_id = v_op.grupo_id
      and op.acao = 'adicionar'
      and op.status in ('pendente','processando','falha','indeterminada')
  ) then
    raise exception 'Existe concessão pendente, em processamento ou indeterminada; remoção bloqueada.';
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

  select * into v_part
  from public.participacoes_grupo
  where aluno_id = v_op.aluno_id
    and grupo_id = v_op.grupo_id
  order by created_at desc, id desc
  limit 1
  for update;

  if not found or v_part.status <> 'remocao_pendente' then
    raise exception 'Participação não está aguardando remoção.';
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
    raise exception 'Grupo inativo, não autorizado, indisponível ou fora do modo controlado.';
  end if;

  update public.participacoes_grupo
  set status = 'removido',
      saiu_em = coalesce(saiu_em, pg_catalog.now())
  where id = v_part.id;

  v_resultado := case
    when pg_catalog.jsonb_typeof(v_op.resultado) = 'object' then v_op.resultado
    else pg_catalog.jsonb_build_object('resultado_anterior', v_op.resultado)
  end;

  v_confirmacoes := case
    when pg_catalog.jsonb_typeof(v_resultado->'confirmacoes') = 'array'
      then v_resultado->'confirmacoes'
    else '[]'::jsonb
  end;

  update public.operacoes_grupo_whatsapp
  set status = 'concluida',
      concluido_em = pg_catalog.now(),
      id_externo = p_id_externo,
      resultado = v_resultado || pg_catalog.jsonb_build_object(
        'confirmacoes',
        v_confirmacoes || pg_catalog.jsonb_build_array(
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


create or replace function public.reivindicar_remocao_especifica_grupo_whatsapp(
  p_worker_id uuid,
  p_operacao_id uuid,
  p_lease_segundos integer default 180
)
returns table(
  operacao_id uuid,
  lease_token uuid,
  lease_expires_at timestamptz,
  participacao_id uuid,
  aluno_id uuid,
  aluno_telefone text,
  grupo_id uuid,
  grupo_jid text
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
  set status = 'indeterminada',
      ultimo_erro = 'Lease expirado; resultado externo precisa ser reconciliado.',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.id = p_operacao_id
    and o.acao = 'remover'
    and o.status = 'processando'
    and (o.lease_expires_at is null or o.lease_expires_at <= pg_catalog.now());

  return query
  with candidato as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join public.participacoes_grupo part
      on part.aluno_id = o.aluno_id
     and part.grupo_id = o.grupo_id
     and part.status = 'remocao_pendente'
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
  join public.participacoes_grupo part
    on part.aluno_id = u.aluno_id and part.grupo_id = u.grupo_id
  join public.alunos a on a.id = u.aluno_id
  join public.grupos_whatsapp g on g.id = u.grupo_id;
end;
$function$;


create or replace function public.reconciliar_remocao_grupo_whatsapp(
  p_operacao_id uuid,
  p_membro_encontrado boolean,
  p_resultado_consulta jsonb default '{}'::jsonb,
  p_observacao text default null::text
)
returns text
language plpgsql
security definer
set search_path to ''
as $function$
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
$function$;

revoke all on function public.confirmar_remocao_grupo_whatsapp(uuid,uuid,uuid,text,jsonb)
  from public, anon, authenticated;
grant execute on function public.confirmar_remocao_grupo_whatsapp(uuid,uuid,uuid,text,jsonb)
  to service_role;

revoke all on function public.reivindicar_remocao_especifica_grupo_whatsapp(uuid,uuid,integer)
  from public, anon, authenticated;
grant execute on function public.reivindicar_remocao_especifica_grupo_whatsapp(uuid,uuid,integer)
  to service_role;

revoke all on function public.reconciliar_remocao_grupo_whatsapp(uuid,boolean,jsonb,text)
  from public, anon, authenticated;
grant execute on function public.reconciliar_remocao_grupo_whatsapp(uuid,boolean,jsonb,text)
  to service_role;

commit;
