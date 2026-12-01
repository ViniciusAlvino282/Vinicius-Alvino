-- Proposta exclusivamente para ensaio descartável, após criação de integracao_privada.
-- Não é migration de implantação. Preserva assinatura, proprietário e ACL da função.
BEGIN;
CREATE OR REPLACE FUNCTION magika_private.perfil()
RETURNS text
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
 SELECT p.perfil
 FROM magika_private.usuarios_perfis p
 WHERE p.usuario_id=auth.uid() AND p.ativo
 AND NOT EXISTS (
   SELECT 1 FROM integracao_privada.identidades i WHERE i.usuario_id=p.usuario_id
 )
$$;
COMMIT;
