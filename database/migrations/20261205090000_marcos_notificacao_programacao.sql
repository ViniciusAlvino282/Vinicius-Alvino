BEGIN;

ALTER TABLE magika_private.marcos_notificacao
 ADD COLUMN horario_envio time CHECK (horario_envio < time '24:00' AND extract(second FROM horario_envio) = 0);

CREATE TABLE magika_private.marcos_notificacao_horarios (
 unico boolean PRIMARY KEY DEFAULT true CHECK (unico),
 horario_padrao time NOT NULL DEFAULT '08:00',
 janela_ativa boolean NOT NULL DEFAULT true,
 janela_inicio time NOT NULL DEFAULT '08:00',
 janela_fim time NOT NULL DEFAULT '20:00',
 revisao bigint NOT NULL DEFAULT 1,
 atualizado_em timestamptz NOT NULL DEFAULT now(),
 atualizado_por uuid,
 CHECK (janela_inicio < janela_fim AND janela_fim < time '24:00'),
 CHECK (horario_padrao < time '24:00' AND (NOT janela_ativa OR horario_padrao BETWEEN janela_inicio AND janela_fim)),
 CHECK (extract(second FROM horario_padrao) = 0 AND extract(second FROM janela_inicio) = 0 AND extract(second FROM janela_fim) = 0)
);
INSERT INTO magika_private.marcos_notificacao_horarios(unico) VALUES (true);
ALTER TABLE magika_private.marcos_notificacao_horarios ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON magika_private.marcos_notificacao_horarios FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION magika_private.marco_validar_horario()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE cfg magika_private.marcos_notificacao_horarios%ROWTYPE;
BEGIN
 IF NEW.mensagem_personalizada IS NOT NULL AND (NEW.ativo OR TG_OP='INSERT' OR NEW.mensagem_personalizada IS DISTINCT FROM OLD.mensagem_personalizada) THEN
  PERFORM magika_private.crm_validar_modelo_mensagem(replace(NEW.mensagem_personalizada,'{dias_restantes}','1'));
 END IF;
 IF NOT NEW.ativo THEN RETURN NEW; END IF;
 SELECT * INTO STRICT cfg FROM magika_private.marcos_notificacao_horarios WHERE unico FOR SHARE;
 IF cfg.janela_ativa AND COALESCE(NEW.horario_envio, cfg.horario_padrao) NOT BETWEEN cfg.janela_inicio AND cfg.janela_fim THEN
  RAISE EXCEPTION 'Horário do marco fora da janela de envio' USING ERRCODE='22023';
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION magika_private.marco_validar_horario() FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER marco_validar_horario
 BEFORE INSERT OR UPDATE ON magika_private.marcos_notificacao
 FOR EACH ROW EXECUTE FUNCTION magika_private.marco_validar_horario();

CREATE FUNCTION public.crm_marcos_horarios_consultar()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 PERFORM magika_private.marco_notificacao_autor(false);
 RETURN (SELECT to_jsonb(h) - 'unico' - 'atualizado_por' FROM magika_private.marcos_notificacao_horarios h WHERE unico);
END $$;

CREATE FUNCTION public.crm_marcos_horarios_salvar(p_revisao bigint, p_horario time, p_janela boolean, p_inicio time, p_fim time)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE ator uuid; cfg magika_private.marcos_notificacao_horarios%ROWTYPE; conflitos text;
BEGIN
 ator:=magika_private.marco_notificacao_autor(false);
 IF p_horario IS NULL OR p_janela IS NULL OR p_inicio IS NULL OR p_fim IS NULL
  OR p_inicio >= p_fim OR p_fim >= time '24:00' OR p_horario >= time '24:00'
  OR extract(second FROM p_horario)<>0 OR extract(second FROM p_inicio)<>0 OR extract(second FROM p_fim)<>0
  OR (p_janela AND p_horario NOT BETWEEN p_inicio AND p_fim) THEN
  RAISE EXCEPTION 'Horário padrão ou janela inválida' USING ERRCODE='22023';
 END IF;
 SELECT * INTO STRICT cfg FROM magika_private.marcos_notificacao_horarios WHERE unico FOR UPDATE;
 IF p_revisao IS DISTINCT FROM cfg.revisao THEN
  RAISE EXCEPTION 'Revisão desatualizada' USING ERRCODE='40001';
 END IF;
 IF p_janela THEN
  SELECT string_agg(nome, ', ' ORDER BY nome) INTO conflitos
  FROM magika_private.marcos_notificacao
  WHERE ativo AND excluido_em IS NULL AND horario_envio NOT BETWEEN p_inicio AND p_fim;
  IF conflitos IS NOT NULL THEN
   RAISE EXCEPTION 'Marcos com horário fora da janela' USING ERRCODE='22023', DETAIL=conflitos;
  END IF;
 END IF;
 UPDATE magika_private.marcos_notificacao_horarios
 SET horario_padrao=p_horario, janela_ativa=p_janela, janela_inicio=p_inicio, janela_fim=p_fim,
     revisao=revisao+1, atualizado_em=now(), atualizado_por=ator WHERE unico RETURNING * INTO cfg;
 RETURN to_jsonb(cfg) - 'unico' - 'atualizado_por';
END $$;

CREATE FUNCTION public.crm_marco_notificacao_horario_salvar(p_id uuid, p_revisao bigint, p_horario time)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE ator uuid; anterior magika_private.marcos_notificacao%ROWTYPE; posterior magika_private.marcos_notificacao%ROWTYPE;
BEGIN
 ator:=magika_private.marco_notificacao_autor(false);
 IF p_horario >= time '24:00' OR extract(second FROM p_horario)<>0 THEN
  RAISE EXCEPTION 'Horário inválido' USING ERRCODE='22023';
 END IF;
 SELECT * INTO anterior FROM magika_private.marcos_notificacao WHERE id=p_id AND excluido_em IS NULL FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Marco não encontrado' USING ERRCODE='P0002'; END IF;
 IF p_revisao IS DISTINCT FROM anterior.revisao THEN RAISE EXCEPTION 'Revisão desatualizada' USING ERRCODE='40001'; END IF;
 UPDATE magika_private.marcos_notificacao SET horario_envio=p_horario, revisao=revisao+1, atualizado_em=now()
 WHERE id=p_id RETURNING * INTO posterior;
 INSERT INTO magika_private.marcos_notificacao_historico(marco_id, ator, operacao, anterior, posterior)
 VALUES (p_id, ator, 'editar', to_jsonb(anterior), to_jsonb(posterior));
 RETURN to_jsonb(posterior);
END $$;

-- Projeção para uma data civil. Nenhuma mutação de fila ou política de recuperação.
CREATE FUNCTION magika_private.projetar_marcos_notificacao(p_dia date, p_referencia timestamptz)
RETURNS TABLE(ancora_id uuid, periodo_final_id uuid, marco_id uuid, marco_nome text, dias_restantes integer,
              horario timestamptz, estado text, origem_modelo text)
LANGUAGE sql STABLE SET search_path TO '' AS $$
 WITH RECURSIVE acessos_confirmados AS (
  SELECT p.id, p.aluno_id, p.grupo_id, p.renovado_de, p.inicio_em, p.termina_em
  FROM public.periodos_acesso p
  LEFT JOIN public.pagamentos pg ON pg.id=p.pagamento_id
  WHERE p.status IN ('ativo','agendado') AND p.grupo_id IS NOT NULL
    AND (p.pagamento_id IS NULL OR pg.status='aprovado')
 ), cadeias AS (
  SELECT p.id AS origem, p.id, p.aluno_id, p.grupo_id, p.inicio_em AS inicio_cobertura, p.termina_em,
         ARRAY[p.id] AS caminho
  FROM acessos_confirmados p
  WHERE p.inicio_em<=p_referencia AND (p.termina_em IS NULL OR p.termina_em>p_referencia)
    AND NOT EXISTS (
     SELECT 1 FROM acessos_confirmados anterior
     WHERE anterior.id=p.renovado_de AND anterior.aluno_id=p.aluno_id AND anterior.grupo_id=p.grupo_id
       AND anterior.inicio_em<=p_referencia AND anterior.termina_em>p_referencia
       AND p.inicio_em<=anterior.termina_em
    )
  UNION ALL
  SELECT c.origem, novo.id, c.aluno_id, c.grupo_id, c.inicio_cobertura, novo.termina_em, c.caminho||novo.id
  FROM cadeias c JOIN acessos_confirmados novo ON novo.renovado_de=c.id
   AND novo.aluno_id=c.aluno_id AND novo.grupo_id=c.grupo_id
   AND novo.inicio_em<=c.termina_em AND (novo.termina_em IS NULL OR novo.termina_em>=c.termina_em)
   AND NOT novo.id=ANY(c.caminho)
 ), cobertura AS (
  SELECT DISTINCT ON (c.origem) c.* FROM cadeias c ORDER BY c.origem, c.termina_em DESC NULLS FIRST, cardinality(c.caminho) DESC, c.id
 ), modelo_padrao AS (
  SELECT EXISTS(SELECT 1 FROM magika_private.modelo_notificacao_bot_unico('acesso_proximo_vencimento')) AS ativo
 ), candidatos AS (
  SELECT c.origem, c.id AS final_id, m.id AS marco, m.nome,
         (c.termina_em AT TIME ZONE 'America/Sao_Paulo')::date-p_dia AS dias,
         (p_dia+COALESCE(m.horario_envio,h.horario_padrao)) AT TIME ZONE 'America/Sao_Paulo' AS previsto,
         count(*) OVER (PARTITION BY c.origem) AS quantidade,
         CASE WHEN m.mensagem_personalizada IS NOT NULL THEN 'personalizado'
              WHEN modelo.ativo THEN 'modelo_ativo' ELSE 'texto_padrao' END AS origem_modelo
  FROM cobertura c
  JOIN magika_private.marcos_notificacao m
    ON m.ativo AND m.excluido_em IS NULL
       AND ((c.termina_em AT TIME ZONE 'America/Sao_Paulo')::date-p_dia)=ANY(m.dias)
  CROSS JOIN magika_private.marcos_notificacao_horarios h
  CROSS JOIN modelo_padrao modelo
  WHERE h.unico AND p_dia>(c.inicio_cobertura AT TIME ZONE 'America/Sao_Paulo')::date
    AND p_dia<(c.termina_em AT TIME ZONE 'America/Sao_Paulo')::date
 )
 SELECT origem, final_id, marco, nome, dias, previsto,
        CASE WHEN quantidade>1 THEN 'conflito'
             WHEN previsto<p_referencia THEN 'horario_passado'
             ELSE 'previsto' END, origem_modelo
 FROM candidatos
$$;
REVOKE ALL ON FUNCTION magika_private.projetar_marcos_notificacao(date,timestamptz) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.crm_marcos_notificacao_simular(p_dia date)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE hoje date:=(now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
 PERFORM magika_private.marco_notificacao_autor(false);
 IF p_dia IS NULL OR p_dia NOT BETWEEN hoje AND hoje+365 THEN
  RAISE EXCEPTION 'Data da simulação fora do intervalo' USING ERRCODE='22023';
 END IF;
 RETURN COALESCE((
  SELECT jsonb_agg(to_jsonb(grupo) ORDER BY grupo.horario, grupo.marco_id, grupo.estado)
  FROM (
   SELECT p.marco_id, p.marco_nome, p.horario, p.dias_restantes, p.estado, p.origem_modelo, count(*) AS acessos
   FROM magika_private.projetar_marcos_notificacao(p_dia, now()) p
   GROUP BY p.marco_id,p.marco_nome,p.horario,p.dias_restantes,p.estado,p.origem_modelo
  ) grupo
 ),'[]'::jsonb);
END $$;

REVOKE ALL ON FUNCTION public.crm_marcos_horarios_consultar(),
 public.crm_marcos_horarios_salvar(bigint,time,boolean,time,time),
 public.crm_marco_notificacao_horario_salvar(uuid,bigint,time),
 public.crm_marcos_notificacao_simular(date) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.crm_marcos_horarios_consultar(),
 public.crm_marcos_horarios_salvar(bigint,time,boolean,time,time),
 public.crm_marco_notificacao_horario_salvar(uuid,bigint,time),
 public.crm_marcos_notificacao_simular(date) TO authenticated;

COMMIT;
