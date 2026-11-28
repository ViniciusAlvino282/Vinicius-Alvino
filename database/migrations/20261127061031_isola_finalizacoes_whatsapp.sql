begin;

CREATE OR REPLACE FUNCTION integracao_privada.finalizar_operacao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_status text, p_erro text, p_resultado jsonb, p_reagendar_em_segundos integer, p_execucao_id uuid, p_identidade uuid)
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

  v_evento := jsonb_build_object(
    'registrada_em', pg_catalog.now(),
    'status', p_status,
    'erro', v_erro,
    'resultado', coalesce(p_resultado, '{}'::jsonb)
  );

  perform 1 from public.operacoes_grupo_whatsapp
  where id=p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade and status='processando' and worker_id=p_worker_id and lease_token=p_lease_token
    and (p_execucao_id is null or acao='adicionar')
  for update;
  if not found then raise exception 'Lease inválido, expirado ou operação não está em processamento.'; end if;
  if p_execucao_id is not null then
    perform integracao_privada.verificar_executor(p_execucao_id);
    if p_resultado is distinct from '{}'::jsonb or p_status is null then
      raise exception 'Resultado de finalização de integração inválido.';
    end if;
  end if;

  update public.operacoes_grupo_whatsapp
  set status = p_status,
      ultimo_erro = v_erro,
      resultado =
        (case
          when pg_catalog.jsonb_typeof(resultado) = 'object'
            then resultado
          else jsonb_build_object('resultado_anterior', resultado)
        end)
        || jsonb_build_object(
          'finalizacoes',
          (case
            when pg_catalog.jsonb_typeof(resultado->'finalizacoes') = 'array'
              then resultado->'finalizacoes'
            else '[]'::jsonb
          end) || jsonb_build_array(v_evento)
        ),
      agendada_para = case
        when p_status = 'falha'
          then pg_catalog.now() + pg_catalog.make_interval(secs => p_reagendar_em_segundos)
        else agendada_para
      end,
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where id=p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade
    and (p_execucao_id is null or acao='adicionar')
    and status = 'processando'
    and worker_id = p_worker_id
    and lease_token = p_lease_token
    and lease_expires_at > pg_catalog.clock_timestamp();

  get diagnostics v_atualizadas = row_count;

  if v_atualizadas = 0 then
    raise exception 'Lease inválido, expirado ou operação não está em processamento.';
  end if;

  return true;
end;
$function$;

CREATE OR REPLACE FUNCTION public.finalizar_operacao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_status text, p_erro text, p_resultado jsonb DEFAULT '{}'::jsonb, p_reagendar_em_segundos integer DEFAULT 60)
 RETURNS boolean
 LANGUAGE sql SECURITY DEFINER SET search_path TO ''
AS $function$
  select integracao_privada.finalizar_operacao_grupo_whatsapp(p_operacao_id,p_worker_id,p_lease_token,p_status,p_erro,p_resultado,p_reagendar_em_segundos,null,null);
$function$;

CREATE FUNCTION public.finalizar_inclusao_integracao(p_execucao_id uuid, p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_status text, p_erro text, p_resultado jsonb DEFAULT '{}'::jsonb, p_reagendar_em_segundos integer DEFAULT 60)
 RETURNS boolean
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return integracao_privada.finalizar_operacao_grupo_whatsapp(p_operacao_id,p_worker_id,p_lease_token,p_status,p_erro,p_resultado,p_reagendar_em_segundos,p_execucao_id,auth.uid());
end;
$function$;

create function public.marcar_indeterminada_criacao_integracao(
  p_execucao_id uuid,p_operacao_id uuid,p_worker_id uuid,p_lease_token uuid,p_motivo text
) returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  perform 1 from public.operacoes_criacao_grupo_whatsapp
  where id=p_operacao_id and execucao_integracao_id=p_execucao_id
    and executor_integracao_lease_id=auth.uid() and worker_id=p_worker_id and lease_token=p_lease_token
  for update;
  if not found then return false; end if;
  perform integracao_privada.verificar_executor(p_execucao_id);

  update public.operacoes_criacao_grupo_whatsapp
  set status='indeterminada',ultimo_erro=left(coalesce(p_motivo,'Resultado externo indeterminado.'),2000),
      worker_id=null,lease_token=null,lease_expires_at=null,updated_at=clock_timestamp()
  where id=p_operacao_id and execucao_integracao_id=p_execucao_id
    and status in ('processando','grupo_criado') and chamada_externa_iniciada_em is not null
    and lease_expires_at > clock_timestamp();
  return found;
end;
$$;

revoke all on function integracao_privada.finalizar_operacao_grupo_whatsapp(uuid,uuid,uuid,text,text,jsonb,integer,uuid,uuid),
  public.finalizar_inclusao_integracao(uuid,uuid,uuid,uuid,text,text,jsonb,integer),
  public.marcar_indeterminada_criacao_integracao(uuid,uuid,uuid,uuid,text)
  from public, anon, authenticated, service_role, magika_integracao;
grant execute on function public.finalizar_inclusao_integracao(uuid,uuid,uuid,uuid,text,text,jsonb,integer),
  public.marcar_indeterminada_criacao_integracao(uuid,uuid,uuid,uuid,text) to magika_integracao;

commit;
