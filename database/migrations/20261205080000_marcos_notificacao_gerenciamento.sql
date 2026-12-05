-- Candidata M08: gerenciamento de marcos. Sem geração de filas ou envio.
-- Dependências: auth.uid(), magika_private.usuarios_perfis (catálogo CRM).
BEGIN;
CREATE TABLE magika_private.marcos_notificacao (
 id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
 nome text NOT NULL CHECK (char_length(btrim(nome)) BETWEEN 1 AND 120),
 antecedencia_max integer NOT NULL CHECK (antecedencia_max BETWEEN 1 AND 365),
 dias integer[] NOT NULL,
 mensagem_personalizada text CHECK (mensagem_personalizada IS NULL OR char_length(btrim(mensagem_personalizada)) BETWEEN 1 AND 4000),
 ativo boolean NOT NULL DEFAULT false,
 excluido_em timestamptz,
 revisao bigint NOT NULL DEFAULT 1,
 criado_em timestamptz NOT NULL DEFAULT now(),
 atualizado_em timestamptz NOT NULL DEFAULT now(),
 CHECK (array_position(dias,NULL) IS NULL),
 CHECK (cardinality(dias)<=antecedencia_max),
 CHECK (NOT ativo OR (excluido_em IS NULL AND cardinality(dias)>0))
);
CREATE TABLE magika_private.marcos_notificacao_historico (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 marco_id uuid NOT NULL REFERENCES magika_private.marcos_notificacao(id),
 ator uuid NOT NULL,
 operacao text NOT NULL CHECK (operacao IN ('criar','editar','excluir')),
 anterior jsonb,
 posterior jsonb NOT NULL,
 criado_em timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE magika_private.marcos_notificacao ENABLE ROW LEVEL SECURITY;
ALTER TABLE magika_private.marcos_notificacao_historico ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON magika_private.marcos_notificacao,magika_private.marcos_notificacao_historico FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION magika_private.marco_notificacao_autor(p_admin boolean)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_ator uuid:=auth.uid();
BEGIN
 IF v_ator IS NULL THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM magika_private.usuarios_perfis
 WHERE usuario_id=v_ator AND ativo AND (perfil='administrador' OR (NOT p_admin AND perfil='operador')) FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 RETURN v_ator;
END $$;
REVOKE ALL ON FUNCTION magika_private.marco_notificacao_autor(boolean) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.crm_marcos_notificacao_listar()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 PERFORM magika_private.marco_notificacao_autor(false);
 RETURN COALESCE((SELECT jsonb_agg(to_jsonb(m) ORDER BY m.nome,m.id)
 FROM magika_private.marcos_notificacao m WHERE m.excluido_em IS NULL),'[]'::jsonb);
END $$;
CREATE FUNCTION public.crm_marco_notificacao_salvar(p_id uuid,p_revisao bigint,p_nome text,p_antecedencia integer,p_dias integer[],p_mensagem text,p_ativo boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_ator uuid; v_ant magika_private.marcos_notificacao%ROWTYPE; v_novo magika_private.marcos_notificacao%ROWTYPE; v_dias integer[];
BEGIN
 v_ator:=magika_private.marco_notificacao_autor(false);
 IF p_nome IS NULL OR char_length(btrim(p_nome)) NOT BETWEEN 1 AND 120 OR p_antecedencia IS NULL OR p_antecedencia NOT BETWEEN 1 AND 365 OR p_dias IS NULL OR p_ativo IS NULL OR COALESCE(array_ndims(p_dias),1)<>1 OR EXISTS(SELECT 1 FROM unnest(p_dias) d WHERE d IS NULL OR d<1 OR d>p_antecedencia) OR (p_mensagem IS NOT NULL AND char_length(btrim(p_mensagem)) NOT BETWEEN 1 AND 4000) THEN
 RAISE EXCEPTION 'Parâmetros inválidos' USING ERRCODE='22023'; END IF;
 SELECT COALESCE(array_agg(DISTINCT d ORDER BY d),'{}'::integer[]) INTO v_dias FROM unnest(p_dias) d;
 IF p_ativo AND cardinality(v_dias)=0 THEN RAISE EXCEPTION 'Selecione ao menos um dia' USING ERRCODE='22023'; END IF;
 IF p_id IS NULL THEN
  IF p_revisao IS NOT NULL THEN RAISE EXCEPTION 'Revisão inválida' USING ERRCODE='22023'; END IF;
  INSERT INTO magika_private.marcos_notificacao(nome,antecedencia_max,dias,mensagem_personalizada,ativo)
  VALUES(btrim(p_nome),p_antecedencia,v_dias,p_mensagem,p_ativo) RETURNING * INTO v_novo;
 ELSE
  SELECT * INTO v_ant FROM magika_private.marcos_notificacao WHERE id=p_id AND excluido_em IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Marco não encontrado' USING ERRCODE='P0002'; END IF;
  IF p_revisao IS DISTINCT FROM v_ant.revisao THEN RAISE EXCEPTION 'Revisão desatualizada' USING ERRCODE='40001'; END IF;
  UPDATE magika_private.marcos_notificacao SET nome=btrim(p_nome),antecedencia_max=p_antecedencia,dias=v_dias,mensagem_personalizada=p_mensagem,ativo=p_ativo,revisao=revisao+1,atualizado_em=now() WHERE id=p_id RETURNING * INTO v_novo;
 END IF;
 INSERT INTO magika_private.marcos_notificacao_historico(marco_id,ator,operacao,anterior,posterior)
 VALUES(v_novo.id,v_ator,CASE WHEN p_id IS NULL THEN 'criar' ELSE 'editar' END,CASE WHEN p_id IS NULL THEN NULL ELSE to_jsonb(v_ant) END,to_jsonb(v_novo));
 RETURN to_jsonb(v_novo);
END $$;
CREATE FUNCTION public.crm_marco_notificacao_excluir(p_id uuid,p_revisao bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_ator uuid; v_ant magika_private.marcos_notificacao%ROWTYPE; v_novo magika_private.marcos_notificacao%ROWTYPE;
BEGIN
 v_ator:=magika_private.marco_notificacao_autor(true);
 SELECT * INTO v_ant FROM magika_private.marcos_notificacao WHERE id=p_id AND excluido_em IS NULL FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Marco não encontrado' USING ERRCODE='P0002'; END IF;
 IF p_revisao IS DISTINCT FROM v_ant.revisao THEN RAISE EXCEPTION 'Revisão desatualizada' USING ERRCODE='40001'; END IF;
 UPDATE magika_private.marcos_notificacao SET ativo=false,excluido_em=now(),atualizado_em=now(),revisao=revisao+1 WHERE id=p_id RETURNING * INTO v_novo;
 INSERT INTO magika_private.marcos_notificacao_historico(marco_id,ator,operacao,anterior,posterior) VALUES(p_id,v_ator,'excluir',to_jsonb(v_ant),to_jsonb(v_novo));
 RETURN to_jsonb(v_novo);
END $$;
CREATE FUNCTION public.crm_marco_notificacao_historico(p_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 PERFORM magika_private.marco_notificacao_autor(true);
 RETURN COALESCE((SELECT jsonb_agg(to_jsonb(h) ORDER BY h.id DESC) FROM (SELECT * FROM magika_private.marcos_notificacao_historico WHERE marco_id=p_id ORDER BY id DESC LIMIT 100) h),'[]'::jsonb);
END $$;
REVOKE ALL ON FUNCTION public.crm_marcos_notificacao_listar(),public.crm_marco_notificacao_salvar(uuid,bigint,text,integer,integer[],text,boolean),public.crm_marco_notificacao_excluir(uuid,bigint),public.crm_marco_notificacao_historico(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.crm_marcos_notificacao_listar(),public.crm_marco_notificacao_salvar(uuid,bigint,text,integer,integer[],text,boolean),public.crm_marco_notificacao_excluir(uuid,bigint),public.crm_marco_notificacao_historico(uuid) TO authenticated;
COMMIT;
