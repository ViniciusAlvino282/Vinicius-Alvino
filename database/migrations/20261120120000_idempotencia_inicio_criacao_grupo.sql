-- Impede reentrada na mutacao externa com o mesmo lease ativo.
-- A primeira autorizacao e unica por operacao.

create or replace function public.marcar_inicio_criacao_grupo_whatsapp(
  p_operacao_id uuid,
  p_worker_id uuid,
  p_lease_token uuid
)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
begin
  update public.operacoes_criacao_grupo_whatsapp
  set chamada_externa_iniciada_em = pg_catalog.now(),
      updated_at = pg_catalog.now()
  where id = p_operacao_id
    and status = 'processando'
    and worker_id = p_worker_id
    and lease_token = p_lease_token
    and lease_expires_at > pg_catalog.now()
    and chamada_externa_iniciada_em is null;

  return found;
end;
$function$;
