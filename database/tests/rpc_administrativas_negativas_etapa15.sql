-- Laboratorio: matriz negativa de 12 RPCs administrativas, sem mutacoes persistentes.
BEGIN;
INSERT INTO auth.users(id) VALUES ('a1520000-0000-4000-8000-000000000001'),('a1520000-0000-4000-8000-000000000002'),('a1520000-0000-4000-8000-000000000003');
INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo) VALUES
 ('a1520000-0000-4000-8000-000000000001','operador',true),
 ('a1520000-0000-4000-8000-000000000002','operador',false);
SET LOCAL ROLE authenticated;
DO $teste$
DECLARE
 ator uuid;
 chamada text;
BEGIN
 FOR ator IN SELECT unnest(ARRAY['a1520000-0000-4000-8000-000000000001','a1520000-0000-4000-8000-000000000002','a1520000-0000-4000-8000-000000000003']::uuid[]) LOOP
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',ator,'role','authenticated')::text,true);
  FOREACH chamada IN ARRAY ARRAY[
   'crm_alterar_modelo_ativo(NULL::uuid,false)',
   'crm_atualizar_bot(NULL::uuid,''x'',''x'')',
   'crm_atualizar_configuracoes_bot(NULL::uuid,1,10)',
   'crm_atualizar_configuracoes_sistema(''x'',''claro'')',
   'crm_atualizar_parametros_gerais(''pt-BR'',''America/Recife'')',
   'crm_atualizar_usuario_acesso(NULL::uuid,''operador'',true,''teste'')',
   'crm_cadastrar_bot(''x'',''+5581999999999'')',
   'crm_consultar_auditoria_acessos()',
   'crm_consultar_auditoria_configuracoes()',
   'crm_curso_publicacao_mvp(NULL::uuid,''publicar'')',
   'crm_decidir_reinicio_bot(NULL::uuid,false,''teste'')',
   'crm_listar_usuarios_acesso()'
  ] LOOP
   BEGIN
    EXECUTE 'SELECT public.'||chamada;
    RAISE EXCEPTION 'RPC administrativa aceita indevidamente: %',chamada;
   EXCEPTION WHEN insufficient_privilege THEN NULL;
   END;
  END LOOP;
 END LOOP;
END $teste$;
RESET ROLE;
ROLLBACK;
