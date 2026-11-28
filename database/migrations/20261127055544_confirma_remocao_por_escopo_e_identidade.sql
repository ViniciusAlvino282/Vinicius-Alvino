begin;

CREATE OR REPLACE FUNCTION integracao_privada.confirmar_remocao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_id_externo text, p_resultado jsonb, p_execucao_id uuid, p_identidade uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_part public.participacoes_grupo%rowtype;
  v_grupo public.grupos_whatsapp%rowtype;
  v_resultado jsonb;
  v_confirmacoes jsonb;
begin
  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade;

  if not found or v_op.acao <> 'remover' then
    raise exception 'Operação de remoção não encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_op.aluno_id::text || ':' || v_op.grupo_id::text, 0)
  );

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade
  for update;

  if not found or v_op.acao <> 'remover' then
    raise exception 'Operação de remoção não encontrada.';
  end if;

  if p_execucao_id is not null then
    perform integracao_privada.verificar_executor(p_execucao_id);
    -- Evidência mínima do adaptador simulado, sem aceitar referências livres.
    if p_resultado is distinct from '{"membro_ausente_confirmado":true}'::jsonb
      or p_lease_token is null or p_worker_id is null
      or v_op.mutacao_titular is distinct from p_worker_id
      or v_op.mutacao_credencial_hash is distinct from
        encode(sha256(convert_to(p_lease_token::text,'UTF8')),'hex')
      or v_op.mutacao_retorno_em is null then
      raise exception using errcode='42501',message='Confirmação de remoção indisponível.';
    end if;

    if v_op.status='concluida' then
      if v_op.id_externo is not distinct from p_id_externo
        and v_op.resultado->'confirmacoes'->-1->'resultado' is not distinct from p_resultado then
        return true;
      end if;
      raise exception using errcode='42501',message='Confirmação de remoção indisponível.';
    end if;
  end if;

  if v_op.status <> 'processando'
     or v_op.worker_id is distinct from p_worker_id
     or v_op.lease_token is distinct from p_lease_token
     or v_op.lease_expires_at is null
     or v_op.lease_expires_at <= pg_catalog.clock_timestamp() then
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
    where op.execucao_integracao_id is not distinct from p_execucao_id and op.aluno_id = v_op.aluno_id
      and op.grupo_id = v_op.grupo_id
      and op.acao = 'adicionar'
      and op.status in ('pendente','processando','falha','indeterminada')
  ) then
    raise exception 'Existe concessão pendente, em processamento ou indeterminada; remoção bloqueada.';
  end if;

  if exists (
    select 1
    from public.periodos_acesso pa
    where pa.execucao_integracao_id is not distinct from p_execucao_id and pa.aluno_id = v_op.aluno_id
      and pa.grupo_id = v_op.grupo_id
      and pa.status in ('ativo','agendado')
      and pa.termina_em > pg_catalog.now()
  ) then
    raise exception 'O aluno possui acesso vigente; remoção bloqueada.';
  end if;

  select * into v_part
  from public.participacoes_grupo
  where execucao_integracao_id is not distinct from p_execucao_id and aluno_id = v_op.aluno_id
    and grupo_id = v_op.grupo_id
  order by created_at desc, id desc
  limit 1
  for update;

  if not found or v_part.status <> 'remocao_pendente' then
    raise exception 'Participação não está aguardando remoção.';
  end if;

  select * into v_grupo
  from public.grupos_whatsapp g
  where g.execucao_integracao_id is not distinct from p_execucao_id and g.id = v_op.grupo_id
    and g.ativo = true
    and g.autorizado = true
    and g.disponivel_no_whatsapp = true
    and g.modo_operacao = 'operacao_controlada'
    and right(g.whatsapp_group_id, 5) = '@g.us';

  if not found then
    raise exception 'Grupo inativo, não autorizado, indisponível ou fora do modo controlado.';
  end if;


  if v_op.lease_expires_at <= pg_catalog.clock_timestamp() then
    raise exception 'Lease expirado durante a confirmação.';
  end if;
  if p_execucao_id is not null then
    perform integracao_privada.verificar_executor(p_execucao_id);
  end if;

  update public.participacoes_grupo
  set status = 'removido',
      saiu_em = coalesce(saiu_em, pg_catalog.now())
  where id = v_part.id and execucao_integracao_id is not distinct from p_execucao_id;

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
  where id = v_op.id and execucao_integracao_id is not distinct from p_execucao_id;

  return true;
end;
$function$;

revoke all on function integracao_privada.confirmar_remocao_grupo_whatsapp(uuid,uuid,uuid,text,jsonb,uuid,uuid) from public, anon, authenticated, service_role, magika_integracao;

CREATE OR REPLACE FUNCTION public.confirmar_remocao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_id_externo text DEFAULT NULL::text, p_resultado jsonb DEFAULT '{}'::jsonb)
 RETURNS boolean
 LANGUAGE sql SECURITY DEFINER SET search_path TO ''
AS $function$
  select integracao_privada.confirmar_remocao_grupo_whatsapp(p_operacao_id,p_worker_id,p_lease_token,p_id_externo,p_resultado,null,null);
$function$;

CREATE FUNCTION public.confirmar_remocao_integracao(p_execucao_id uuid, p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_id_externo text DEFAULT NULL::text, p_resultado jsonb DEFAULT '{}'::jsonb)
 RETURNS boolean
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return integracao_privada.confirmar_remocao_grupo_whatsapp(p_operacao_id,p_worker_id,p_lease_token,p_id_externo,p_resultado,p_execucao_id,auth.uid());
end;
$function$;

revoke all on function public.confirmar_remocao_integracao(uuid,uuid,uuid,uuid,text,jsonb) from public, anon, authenticated, service_role, magika_integracao;

grant execute on function public.confirmar_remocao_integracao(uuid,uuid,uuid,uuid,text,jsonb) to magika_integracao;

CREATE OR REPLACE FUNCTION integracao_privada.finalizar_remocao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_status text, p_erro text, p_resultado jsonb, p_reagendar_em_segundos integer, p_execucao_id uuid, p_identidade uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_atualizadas integer;
  v_erro text;
  v_evento jsonb;
begin
  if p_status not in ('falha','indeterminada') then
    raise exception 'Status final inválido; use falha ou indeterminada.';
  end if;
  if p_status = 'falha'
     and (p_reagendar_em_segundos is null
       or p_reagendar_em_segundos < 0
       or p_reagendar_em_segundos > 86400) then
    raise exception 'Intervalo de reagendamento inválido.';
  end if;

  v_erro := left(coalesce(p_erro, 'Falha sem descrição.'), 2000);
  v_evento := pg_catalog.jsonb_build_object(
    'registrada_em', pg_catalog.now(),
    'status', p_status,
    'erro', v_erro,
    'resultado', coalesce(p_resultado, '{}'::jsonb)
  );

  perform 1 from public.operacoes_grupo_whatsapp
  where id = p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade and acao='remover'
    and status='processando' and worker_id=p_worker_id and lease_token=p_lease_token
  for update;
  if not found then
    raise exception 'Lease inválido, expirado ou operação de remoção não está em processamento.';
  end if;
  if p_execucao_id is not null then
    perform integracao_privada.verificar_executor(p_execucao_id);
  end if;

  update public.operacoes_grupo_whatsapp
  set status = p_status,
      ultimo_erro = v_erro,
      resultado =
        (case
          when pg_catalog.jsonb_typeof(resultado) = 'object'
            then resultado
          else pg_catalog.jsonb_build_object('resultado_anterior', resultado)
        end)
        || pg_catalog.jsonb_build_object(
          'finalizacoes',
          (case
            when pg_catalog.jsonb_typeof(resultado->'finalizacoes') = 'array'
              then resultado->'finalizacoes'
            else '[]'::jsonb
          end) || pg_catalog.jsonb_build_array(v_evento)
        ),
      agendada_para = case
        when p_status = 'falha'
        then pg_catalog.now()
          + pg_catalog.make_interval(secs => p_reagendar_em_segundos)
        else agendada_para
      end,
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where id = p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade
    and acao = 'remover'
    and status = 'processando'
    and worker_id = p_worker_id
    and lease_token = p_lease_token
    and lease_expires_at > pg_catalog.clock_timestamp();

  get diagnostics v_atualizadas = row_count;
  if v_atualizadas = 0 then
    raise exception 'Lease inválido, expirado ou operação de remoção não está em processamento.';
  end if;

  return true;
end;
$function$;

revoke all on function integracao_privada.finalizar_remocao_grupo_whatsapp(uuid,uuid,uuid,text,text,jsonb,integer,uuid,uuid) from public, anon, authenticated, service_role, magika_integracao;

CREATE OR REPLACE FUNCTION public.finalizar_remocao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_status text, p_erro text, p_resultado jsonb DEFAULT '{}'::jsonb, p_reagendar_em_segundos integer DEFAULT 300)
 RETURNS boolean
 LANGUAGE sql SECURITY DEFINER SET search_path TO ''
AS $function$
  select integracao_privada.finalizar_remocao_grupo_whatsapp(p_operacao_id,p_worker_id,p_lease_token,p_status,p_erro,p_resultado,p_reagendar_em_segundos,null,null);
$function$;

CREATE FUNCTION public.finalizar_remocao_integracao(p_execucao_id uuid, p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_status text, p_erro text, p_resultado jsonb DEFAULT '{}'::jsonb, p_reagendar_em_segundos integer DEFAULT 300)
 RETURNS boolean
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  if p_resultado is distinct from '{}'::jsonb then
    raise exception 'Resultado de finalização de integração inválido.';
  end if;
  return integracao_privada.finalizar_remocao_grupo_whatsapp(p_operacao_id,p_worker_id,p_lease_token,p_status,p_erro,'{}'::jsonb,p_reagendar_em_segundos,p_execucao_id,auth.uid());
end;
$function$;

revoke all on function public.finalizar_remocao_integracao(uuid,uuid,uuid,uuid,text,text,jsonb,integer) from public, anon, authenticated, service_role, magika_integracao;

grant execute on function public.finalizar_remocao_integracao(uuid,uuid,uuid,uuid,text,text,jsonb,integer) to magika_integracao;

commit;
