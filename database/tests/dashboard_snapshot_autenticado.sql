-- MAGIKA CRM: auditoria transacional da RPC de leitura do Dashboard.
-- Requer perfis ativos de administrador e operador no Supabase.
-- Executar no PostgreSQL com permissao para SET LOCAL ROLE authenticated.
\set ON_ERROR_STOP on
BEGIN;
DO $test$
DECLARE
  adm uuid; opr uuid; admin_data jsonb; oper_data jsonb; negado boolean := false;
BEGIN
  SELECT usuario_id INTO STRICT adm FROM magika_private.usuarios_perfis WHERE ativo AND perfil='administrador';
  SELECT usuario_id INTO STRICT opr FROM magika_private.usuarios_perfis WHERE ativo AND perfil='operador';

  IF has_function_privilege('anon','public.crm_dashboard_snapshot()','EXECUTE') THEN
    RAISE EXCEPTION 'Anon executa a RPC';
  END IF;
  IF NOT has_function_privilege('authenticated','public.crm_dashboard_snapshot()','EXECUTE') THEN
    RAISE EXCEPTION 'Authenticated nao executa a RPC';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',adm::text,true);
  SET LOCAL ROLE authenticated;
  admin_data := public.crm_dashboard_snapshot();
  IF admin_data->>'perfil'<>'administrador' OR jsonb_array_length(admin_data->'dashboard')<>1
      OR jsonb_array_length(admin_data->'students')<1 THEN
    RAISE EXCEPTION 'Snapshot do admin invalido';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',opr::text,true);
  oper_data := public.crm_dashboard_snapshot();
  IF oper_data->>'perfil'<>'operador'
     OR jsonb_array_length(oper_data->'students')=0
     OR oper_data->'students'<>admin_data->'students'
     OR oper_data->'groups'<>admin_data->'groups'
     OR oper_data->'access'<>admin_data->'access'
     OR oper_data->'accessUpcoming'<>admin_data->'accessUpcoming' THEN
    RAISE EXCEPTION 'Operador sem leitura operacional de alunos/grupos/acessos';
  END IF;
  IF oper_data->'payments'<>admin_data->'payments'
     OR oper_data->'notifications'<>admin_data->'notifications'
     OR oper_data->'operations'<>admin_data->'operations' THEN
    RAISE EXCEPTION 'Operador sem acesso de leitura as pendencias';
  END IF;
  IF jsonb_array_length(oper_data->'notifications')=0
     OR jsonb_array_length(oper_data->'operations')=0 THEN
    RAISE EXCEPTION 'Fixture sem notificacoes ou remocoes para testar';
  END IF;
  IF (admin_data->'dashboard'->0->>'alunos')::int <> (oper_data->'dashboard'->0->>'alunos')::int THEN
    RAISE EXCEPTION 'Contagens diferentes por perfil';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
  BEGIN
    PERFORM public.crm_dashboard_snapshot();
  EXCEPTION WHEN insufficient_privilege THEN
    negado := true;
  END;
  IF NOT negado THEN
    RAISE EXCEPTION 'Usuario sem perfil leu snapshot';
  END IF;

  PERFORM set_config('request.jwt.claim.sub','',true);
  negado := false;
  BEGIN
    PERFORM public.crm_dashboard_snapshot();
  EXCEPTION WHEN insufficient_privilege THEN
    negado := true;
  END;
  IF NOT negado THEN
    RAISE EXCEPTION 'JWT ausente leu snapshot';
  END IF;
  RESET ROLE;
  RAISE NOTICE 'Dashboard autenticado: casos SQL aprovados';
END
$test$;
ROLLBACK;
