-- Reversao estrutural somente antes de haver dados. Nunca descarta historico.
BEGIN;
LOCK TABLE magika_private.marcos_notificacao, magika_private.marcos_notificacao_historico IN ACCESS EXCLUSIVE MODE;
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM magika_private.marcos_notificacao)
     OR EXISTS (SELECT 1 FROM magika_private.marcos_notificacao_historico) THEN
    RAISE EXCEPTION 'M08: reversao estrutural bloqueada por dados existentes' USING ERRCODE='55000';
  END IF;
END
$guard$;
DROP FUNCTION public.crm_marco_notificacao_historico(uuid);
DROP FUNCTION public.crm_marco_notificacao_excluir(uuid,bigint);
DROP FUNCTION public.crm_marco_notificacao_salvar(uuid,bigint,text,integer,integer[],text,boolean);
DROP FUNCTION public.crm_marcos_notificacao_listar();
DROP FUNCTION magika_private.marco_notificacao_autor(boolean);
DROP TABLE magika_private.marcos_notificacao_historico;
DROP TABLE magika_private.marcos_notificacao;
COMMIT;
