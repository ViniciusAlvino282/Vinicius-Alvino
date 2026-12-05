BEGIN;
-- Reversão estrutural apenas antes de uso dos novos horários. Preservar histórico.
LOCK TABLE magika_private.marcos_notificacao, magika_private.marcos_notificacao_horarios IN ACCESS EXCLUSIVE MODE;
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM magika_private.marcos_notificacao_horarios WHERE revisao<>1)
    OR EXISTS (SELECT 1 FROM magika_private.marcos_notificacao WHERE horario_envio IS NOT NULL)
    OR EXISTS (SELECT 1 FROM magika_private.marcos_notificacao_historico
               WHERE anterior->>'horario_envio' IS NOT NULL OR posterior->>'horario_envio' IS NOT NULL) THEN
  RAISE EXCEPTION 'reversao da programacao bloqueada: preservar horarios e historico';
 END IF;
END $$;
DROP FUNCTION public.crm_marcos_notificacao_simular(date);
DROP FUNCTION magika_private.projetar_marcos_notificacao(date,timestamptz);
DROP FUNCTION public.crm_marco_notificacao_horario_salvar(uuid,bigint,time);
DROP FUNCTION public.crm_marcos_horarios_salvar(bigint,time,boolean,time,time);
DROP FUNCTION public.crm_marcos_horarios_consultar();
DROP TRIGGER marco_validar_horario ON magika_private.marcos_notificacao;
DROP FUNCTION magika_private.marco_validar_horario();
DROP TABLE magika_private.marcos_notificacao_horarios;
ALTER TABLE magika_private.marcos_notificacao DROP COLUMN horario_envio;
COMMIT;
