-- Prototipo de identidade operacional, sem alterar reivindicacoes existentes.
-- Cadastro privilegiado: nao confundir UUID declarado pelo worker com autenticacao.
BEGIN;
DO $$ BEGIN IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' OR session_user <> 'postgres' THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $$;
CREATE TABLE magika_private.vinculos_workers_operacionais (
 worker_id uuid PRIMARY KEY,
 sessao_id uuid NOT NULL REFERENCES public.sessoes_bot(id) ON DELETE RESTRICT,
 usuario_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 finalidade text NOT NULL CHECK(finalidade IN ('criacao','inclusao','remocao','notificacao')),
 valido_ate timestamptz NOT NULL CHECK(isfinite(valido_ate)),
 revogado_em timestamptz,
 criado_em timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE magika_private.vinculos_workers_operacionais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON magika_private.vinculos_workers_operacionais FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION magika_private.validar_vinculo_worker_operacional(p_worker_id uuid,p_bot_id uuid,p_sessao_id uuid,p_finalidade text)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE teto integer;
BEGIN
 IF auth.uid() IS NULL OR p_worker_id IS NULL OR p_bot_id IS NULL OR p_sessao_id IS NULL THEN
  RAISE EXCEPTION 'Identidade operacional indisponivel' USING ERRCODE='42501';
 END IF;
 -- Lock order: bot, session, configuration, binding. No client-supplied identity trusted.
 PERFORM 1 FROM public.bots b WHERE b.id=p_bot_id AND b.ativo AND b.habilitado_operacao FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Identidade operacional indisponivel' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM public.sessoes_bot s WHERE s.id=p_sessao_id AND s.bot_id=p_bot_id AND s.estado='conectado' AND s.encerrado_em IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Identidade operacional indisponivel' USING ERRCODE='42501'; END IF;
 SELECT c.limite_tentativas INTO teto FROM public.configuracoes_bot c WHERE c.bot_id=p_bot_id FOR SHARE;
 IF teto IS NULL THEN RAISE EXCEPTION 'Identidade operacional indisponivel' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM magika_private.vinculos_workers_operacionais v WHERE v.worker_id=p_worker_id AND v.sessao_id=p_sessao_id AND v.usuario_id=auth.uid() AND v.finalidade=p_finalidade AND v.revogado_em IS NULL AND v.valido_ate>clock_timestamp() FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Identidade operacional indisponivel' USING ERRCODE='42501'; END IF;
 RETURN teto;
END $$;
REVOKE ALL ON FUNCTION magika_private.validar_vinculo_worker_operacional(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.verificar_worker_operacional(p_worker_id uuid,p_bot_id uuid,p_sessao_id uuid,p_finalidade text)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
 SELECT magika_private.validar_vinculo_worker_operacional(p_worker_id,p_bot_id,p_sessao_id,p_finalidade) IS NOT NULL;
$$;
REVOKE ALL ON FUNCTION public.verificar_worker_operacional(uuid,uuid,uuid,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.verificar_worker_operacional(uuid,uuid,uuid,text) TO authenticated;
COMMIT;
