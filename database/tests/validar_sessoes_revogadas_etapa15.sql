-- Ensaio candidato, exclusivamente em catalogo descartavel.
-- Nao e migration. Substituicao de perfil() revertida ao final.
BEGIN;
DO $guard$
BEGIN
 IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' THEN
  RAISE EXCEPTION 'Ensaio exige banco descartavel do runner';
 END IF;
END $guard$;
CREATE OR REPLACE FUNCTION magika_private.perfil()
RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $func$
 SELECT p.perfil FROM magika_private.usuarios_perfis p
 JOIN auth.sessions s ON s.user_id=p.usuario_id
 WHERE p.usuario_id=auth.uid() AND p.ativo
 AND s.id::text=(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'session_id')
 AND (s.not_after IS NULL OR s.not_after>statement_timestamp())
 AND NOT EXISTS (SELECT 1 FROM integracao_privada.identidades i WHERE i.usuario_id=p.usuario_id)
$func$;

INSERT INTO auth.users(id) VALUES
 ('a1530000-0000-4000-8000-000000000001'),('a1530000-0000-4000-8000-000000000002');
INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo) VALUES
 ('a1530000-0000-4000-8000-000000000001','administrador',true),
 ('a1530000-0000-4000-8000-000000000002','operador',true);
INSERT INTO auth.sessions(id,user_id,created_at,updated_at,not_after,aal) VALUES
 ('a1530000-0000-4000-9000-000000000001','a1530000-0000-4000-8000-000000000001',now(),now(),null,'aal1'),
 ('a1530000-0000-4000-9000-000000000002','a1530000-0000-4000-8000-000000000001',now(),now(),null,'aal1'),
 ('a1530000-0000-4000-9000-000000000003','a1530000-0000-4000-8000-000000000002',now(),now(),null,'aal1'),
 ('a1530000-0000-4000-9000-000000000004','a1530000-0000-4000-8000-000000000001',now(),now(),now()-interval '1 second','aal1');

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims','{"sub":"a1530000-0000-4000-8000-000000000001","role":"authenticated","session_id":"a1530000-0000-4000-9000-000000000001"}',true);
DO $positivo$
BEGIN
 IF public.crm_consultar_meu_perfil() IS DISTINCT FROM to_jsonb('administrador'::text) THEN
  RAISE EXCEPTION 'Administrador com sessao ativa bloqueado';
 END IF;
 PERFORM public.crm_listar_usuarios_acesso();
END $positivo$;
RESET ROLE;
-- Representa exclusao de sessao pelo Auth. Nao prova comportamento GoTrue real.
DELETE FROM auth.sessions WHERE id='a1530000-0000-4000-9000-000000000001';
SET LOCAL ROLE authenticated;
DO $negativo$
DECLARE
 sid text;
 chamada text;
BEGIN
 FOREACH sid IN ARRAY ARRAY['a1530000-0000-4000-9000-000000000001',
 'a1530000-0000-4000-9000-000000000003','a1530000-0000-4000-9000-000000000004','invalido',''] LOOP
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub','a1530000-0000-4000-8000-000000000001','role','authenticated','session_id',sid)::text,true);
  FOREACH chamada IN ARRAY ARRAY['crm_consultar_meu_perfil()','crm_dashboard_snapshot()','crm_listar_usuarios_acesso()'] LOOP
   BEGIN
    EXECUTE 'SELECT public.'||chamada;
    RAISE EXCEPTION 'Sessao invalida aceita por %',chamada;
   EXCEPTION WHEN insufficient_privilege THEN NULL;
   END;
  END LOOP;
 END LOOP;
 -- Logout local nao deve revogar outra sessao legitima do mesmo usuario.
 PERFORM set_config('request.jwt.claims','{"sub":"a1530000-0000-4000-8000-000000000001","role":"authenticated","session_id":"a1530000-0000-4000-9000-000000000002"}',true);
 IF public.crm_consultar_meu_perfil() IS DISTINCT FROM to_jsonb('administrador'::text) THEN
  RAISE EXCEPTION 'Outra sessao legitima foi bloqueada';
 END IF;
 PERFORM public.crm_listar_usuarios_acesso();
 PERFORM set_config('request.jwt.claims','{"sub":"a1530000-0000-4000-8000-000000000002","role":"authenticated","session_id":"a1530000-0000-4000-9000-000000000003"}',true);
 IF public.crm_consultar_meu_perfil() IS DISTINCT FROM to_jsonb('operador'::text) THEN
  RAISE EXCEPTION 'Operador legitimo bloqueado';
 END IF;
 PERFORM public.crm_dashboard_snapshot();
END $negativo$;
RESET ROLE;
ROLLBACK;
