BEGIN;

CREATE TABLE IF NOT EXISTS magika_private.marcos_operacao (
 unico boolean PRIMARY KEY DEFAULT true CHECK (unico),
 modo text NOT NULL DEFAULT 'legado' CHECK (modo IN ('legado','marcos','pausado')),
 atualizado_em timestamptz NOT NULL DEFAULT clock_timestamp()
);
INSERT INTO magika_private.marcos_operacao DEFAULT VALUES ON CONFLICT DO NOTHING;
CREATE TABLE IF NOT EXISTS magika_private.marcos_oportunidades (
 aluno_id uuid NOT NULL,
 grupo_id uuid NOT NULL,
 dia date NOT NULL,
 inicio_cobertura timestamptz NOT NULL,
 vencimento timestamptz NOT NULL,
 marco_id uuid,
 agendada_para timestamptz,
 encerra_em timestamptz,
 estado text NOT NULL CHECK (estado IN ('prevista','conflito','materializada','encerrada')),
 motivo text,
 decisao jsonb NOT NULL,
 notificacao_id uuid UNIQUE REFERENCES public.notificacoes(id),
 atualizado_em timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY (aluno_id,grupo_id,dia)
);
CREATE TABLE IF NOT EXISTS magika_private.marcos_oportunidades_historico (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 registrou_em timestamptz NOT NULL DEFAULT clock_timestamp(),
 anterior jsonb,
 posterior jsonb NOT NULL
);
ALTER TABLE magika_private.marcos_operacao ENABLE ROW LEVEL SECURITY;
ALTER TABLE magika_private.marcos_oportunidades ENABLE ROW LEVEL SECURITY;
ALTER TABLE magika_private.marcos_oportunidades_historico ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON magika_private.marcos_operacao,magika_private.marcos_oportunidades,
 magika_private.marcos_oportunidades_historico FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION magika_private.marcos_auditar_oportunidade()
RETURNS trigger LANGUAGE plpgsql SET search_path TO '' AS $$
BEGIN
 INSERT INTO magika_private.marcos_oportunidades_historico(anterior,posterior)
 VALUES (CASE WHEN TG_OP='UPDATE' THEN to_jsonb(OLD) END,to_jsonb(NEW));
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION magika_private.marcos_auditar_oportunidade() FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE TRIGGER marcos_auditar_oportunidade AFTER INSERT OR UPDATE ON magika_private.marcos_oportunidades
 FOR EACH ROW EXECUTE FUNCTION magika_private.marcos_auditar_oportunidade();

-- A cobertura contínua é a união de períodos confirmados do mesmo aluno e grupo.
-- A data civil, junto à regra de excluir o dia de início, identifica uma única
-- oportunidade por destinatário e grupo, mesmo que o período ou o marco mude.
CREATE OR REPLACE FUNCTION magika_private.marcos_candidatos_operacionais(
 p_dia date,p_agora timestamptz,p_aluno uuid DEFAULT NULL,p_grupo uuid DEFAULT NULL)
RETURNS TABLE(aluno_id uuid,grupo_id uuid,periodo_id uuid,inicio timestamptz,vencimento timestamptz,
 marco_id uuid,previsto timestamptz,fim timestamptz,mensagem text,revisao bigint,revisao_horario bigint)
LANGUAGE sql STABLE SET search_path TO '' AS $$
 WITH elegiveis AS (
  SELECT DISTINCT p.aluno_id,p.grupo_id FROM public.periodos_acesso p
  LEFT JOIN public.pagamentos pg ON pg.id=p.pagamento_id
  WHERE p.status IN ('ativo','agendado') AND p.grupo_id IS NOT NULL
   AND p.inicio_em<=p_agora AND (p.termina_em IS NULL OR p_agora<p.termina_em)
   AND (p.pagamento_id IS NULL OR pg.status='aprovado')
   AND to_jsonb(p)->>'execucao_integracao_id' IS NULL
   AND (p_aluno IS NULL OR p.aluno_id=p_aluno) AND (p_grupo IS NULL OR p.grupo_id=p_grupo)
 ), periodos AS (
  SELECT p.* FROM public.periodos_acesso p
  JOIN elegiveis e USING(aluno_id,grupo_id)
  LEFT JOIN public.pagamentos pg ON pg.id=p.pagamento_id
  WHERE p.status IN ('ativo','agendado','vencido')
   AND (p.pagamento_id IS NULL OR pg.status='aprovado')
   AND to_jsonb(p)->>'execucao_integracao_id' IS NULL
   AND (p.termina_em IS NULL OR p.termina_em>p.inicio_em)
 ), uniao AS (
  SELECT p.aluno_id,p.grupo_id,range_agg(tstzrange(p.inicio_em,p.termina_em,'[)')) AS cobertura
  FROM periodos p GROUP BY p.aluno_id,p.grupo_id
 ), vigentes AS (
  SELECT u.aluno_id,u.grupo_id,r.faixa,lower(r.faixa) AS inicio,upper(r.faixa) AS vencimento
  FROM uniao u CROSS JOIN LATERAL unnest(u.cobertura) r(faixa)
  WHERE r.faixa @> p_agora AND NOT upper_inf(r.faixa)
 ), detalhes AS (
  SELECT v.*,p.id AS periodo_id,a.nome AS aluno,g.nome AS grupo,c.nome AS curso,t.nome AS turma,
         (v.vencimento AT TIME ZONE 'America/Sao_Paulo')::date-p_dia AS dias
  FROM vigentes v
  JOIN LATERAL (
   SELECT pa.id,pa.matricula_id FROM periodos pa
   WHERE pa.aluno_id=v.aluno_id AND pa.grupo_id=v.grupo_id
     AND v.faixa @> pa.inicio_em AND pa.termina_em=v.vencimento
   ORDER BY pa.inicio_em,pa.id LIMIT 1
  ) p ON true
  JOIN public.alunos a ON a.id=v.aluno_id
  JOIN public.grupos_whatsapp g ON g.id=v.grupo_id
  LEFT JOIN public.matriculas mat ON mat.id=p.matricula_id
  LEFT JOIN public.turmas t ON t.id=COALESCE(mat.turma_id,g.turma_id)
  LEFT JOIN public.cursos c ON c.id=COALESCE(mat.curso_id,t.curso_id)
  WHERE p_dia>(v.inicio AT TIME ZONE 'America/Sao_Paulo')::date
    AND p_dia<(v.vencimento AT TIME ZONE 'America/Sao_Paulo')::date
 ), textos AS (
  SELECT d.*,m.id AS marco,m.revisao,m.mensagem_personalizada,h.revisao AS revisao_horario,
   (p_dia+COALESCE(m.horario_envio,h.horario_padrao)) AT TIME ZONE 'America/Sao_Paulo' AS previsto,
   (CASE WHEN h.janela_ativa THEN p_dia+h.janela_fim ELSE (p_dia+1)::timestamp END)
     AT TIME ZONE 'America/Sao_Paulo' AS fim
  FROM detalhes d JOIN magika_private.marcos_notificacao m ON m.ativo AND m.excluido_em IS NULL AND d.dias=ANY(m.dias)
  CROSS JOIN magika_private.marcos_notificacao_horarios h
 )
 SELECT x.aluno_id,x.grupo_id,x.periodo_id,x.inicio,x.vencimento,x.marco,x.previsto,x.fim,
  CASE WHEN x.mensagem_personalizada IS NULL THEN
    magika_private.renderizar_notificacao_futura('acesso_proximo_vencimento',
     'Olá, '||x.aluno||'! Seu acesso ao grupo '||x.grupo||' vence em '||
      to_char(x.vencimento AT TIME ZONE 'America/Sao_Paulo','DD/MM/YYYY')||'.',
      x.aluno,x.grupo,x.curso,x.turma,x.vencimento)
   ELSE
    replace(replace(replace(replace(replace(
     magika_private.crm_validar_modelo_mensagem(replace(x.mensagem_personalizada,'{dias_restantes}',x.dias::text)),
     '{nome_aluno}',x.aluno),'{nome_grupo}',x.grupo),'{nome_curso}',coalesce(x.curso,'')),
     '{nome_turma}',coalesce(x.turma,'')),'{data_vencimento}',to_char(x.vencimento AT TIME ZONE 'America/Sao_Paulo','DD/MM/YYYY'))
  END,x.revisao,x.revisao_horario
 FROM textos x
$$;

-- Escolha canônica somente quando as alternativas são operacionalmente equivalentes.
CREATE OR REPLACE FUNCTION magika_private.marcos_decidir_operacao(
 p_dia date,p_agora timestamptz,p_aluno uuid DEFAULT NULL,p_grupo uuid DEFAULT NULL)
RETURNS TABLE(aluno_id uuid,grupo_id uuid,periodo_id uuid,inicio timestamptz,vencimento timestamptz,
 marco_id uuid,previsto timestamptz,fim timestamptz,mensagem text,decisao jsonb)
LANGUAGE sql STABLE SET search_path TO '' AS $$
 WITH candidatos AS MATERIALIZED (
  SELECT * FROM magika_private.marcos_candidatos_operacionais(p_dia,p_agora,p_aluno,p_grupo)
 ), escolhas AS (
  SELECT c.aluno_id,c.grupo_id,
         count(DISTINCT (c.previsto,c.fim,c.mensagem))=1 AS equivalente,
         jsonb_agg(jsonb_build_object('marco_id',c.marco_id,'revisao',c.revisao,
           'revisao_horario',c.revisao_horario,'horario',c.previsto) ORDER BY c.marco_id) AS considerados
  FROM candidatos c GROUP BY c.aluno_id,c.grupo_id
 )
 SELECT DISTINCT ON (c.aluno_id,c.grupo_id) c.aluno_id,c.grupo_id,c.periodo_id,c.inicio,c.vencimento,
  CASE WHEN e.equivalente THEN c.marco_id END,c.previsto,c.fim,
  CASE WHEN e.equivalente THEN c.mensagem END,
  jsonb_build_object('considerados',e.considerados,'criterio',CASE WHEN NOT e.equivalente THEN 'sem_precedencia_aprovada'
   WHEN jsonb_array_length(e.considerados)>1 THEN 'mesma_mensagem_e_horario' ELSE 'unico_elegivel' END)
 FROM candidatos c JOIN escolhas e USING(aluno_id,grupo_id)
 ORDER BY c.aluno_id,c.grupo_id,c.marco_id
$$;

CREATE OR REPLACE FUNCTION magika_private.marcos_legacy(p public.notificacoes)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT to_jsonb(p)->>'execucao_integracao_id' IS NULL AND p.tipo='acesso_proximo_vencimento'
  AND p.chave_evento ~ '^acesso_proximo_vencimento:[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$'
  AND (p.periodo_acesso_id IS NULL OR p.chave_evento='acesso_proximo_vencimento:'||p.periodo_acesso_id::text)
$$;

CREATE OR REPLACE FUNCTION magika_private.marcos_mudar_modo(p_modo text)
RETURNS void LANGUAGE plpgsql SET search_path TO '' AS $$
DECLARE v_modo text;
BEGIN
 IF p_modo IS NULL OR p_modo NOT IN ('marcos','pausado') THEN
  RAISE EXCEPTION 'Modo inválido. A reversão operacional é a pausa.' USING ERRCODE='22023';
 END IF;
 PERFORM pg_advisory_xact_lock(805,51);
 SELECT modo INTO STRICT v_modo FROM magika_private.marcos_operacao WHERE unico FOR UPDATE;
 IF p_modo='marcos' AND v_modo<>'marcos' THEN
  -- Impede reserva concorrente de um aviso legado enquanto a fila é inspecionada.
  LOCK TABLE public.notificacoes IN SHARE ROW EXCLUSIVE MODE;
  IF EXISTS (
   SELECT 1 FROM public.notificacoes n WHERE magika_private.marcos_legacy(n) AND n.status='processando'
  ) THEN RAISE EXCEPTION 'Drene ou reconcilie os avisos legados em processamento' USING ERRCODE='55000'; END IF;
  UPDATE public.notificacoes n SET status='cancelada',ultimo_erro='Transição M08: aviso legado sem envio iniciado',
   worker_id=NULL,lease_token=NULL,lease_expires_at=NULL
  WHERE magika_private.marcos_legacy(n) AND n.status IN ('pendente','falha') AND n.envio_iniciado_em IS NULL;
 END IF;
 UPDATE magika_private.marcos_operacao SET modo=p_modo,atualizado_em=clock_timestamp() WHERE unico;
END $$;

CREATE OR REPLACE FUNCTION magika_private.marcos_bloqueio(
 o magika_private.marcos_oportunidades, p public.notificacoes, instante timestamptz)
RETURNS text LANGUAGE plpgsql VOLATILE SET search_path TO '' AS $$
DECLARE d record;
BEGIN
 IF o.dia<>(instante AT TIME ZONE 'America/Sao_Paulo')::date OR instante>=o.encerra_em THEN
  RETURN 'janela_encerrada';
 END IF;
 IF (SELECT modo FROM magika_private.marcos_operacao WHERE unico)<>'marcos' THEN RETURN 'operacao_pausada'; END IF;
 SELECT * INTO d FROM magika_private.marcos_decidir_operacao(o.dia,instante,o.aluno_id,o.grupo_id);
 IF NOT FOUND OR d.marco_id IS DISTINCT FROM o.marco_id
  OR d.vencimento IS DISTINCT FROM o.vencimento OR d.previsto IS DISTINCT FROM o.agendada_para
  OR d.fim IS DISTINCT FROM o.encerra_em OR d.mensagem IS DISTINCT FROM p.mensagem
  OR d.decisao IS DISTINCT FROM o.decisao THEN RETURN 'programacao_obsoleta'; END IF;
 RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION magika_private.marcos_controlar_fila()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE o magika_private.marcos_oportunidades; instante timestamptz; motivo text;
BEGIN
 IF OLD.tipo<>'acesso_proximo_vencimento' OR OLD.envio_iniciado_em IS NOT NULL THEN RETURN NEW; END IF;
 IF NOT (NEW.status='processando' OR NEW.status='falha') THEN RETURN NEW; END IF;
 SELECT * INTO o FROM magika_private.marcos_oportunidades WHERE notificacao_id=OLD.id;
 IF NOT FOUND THEN RETURN NEW; END IF;
 -- A reserva e o início cedem quando uma edição relevante está em andamento.
 IF NEW.status='processando' THEN
  BEGIN
   PERFORM 1 FROM magika_private.marcos_operacao WHERE unico FOR SHARE NOWAIT;
   PERFORM 1 FROM magika_private.marcos_notificacao_horarios WHERE unico FOR SHARE NOWAIT;
   LOCK TABLE magika_private.marcos_notificacao IN SHARE MODE NOWAIT;
   PERFORM 1 FROM public.periodos_acesso p
    WHERE p.aluno_id=o.aluno_id AND p.grupo_id=o.grupo_id FOR UPDATE NOWAIT;
   PERFORM 1 FROM public.pagamentos pg JOIN public.periodos_acesso p ON p.pagamento_id=pg.id
    WHERE p.aluno_id=o.aluno_id AND p.grupo_id=o.grupo_id FOR SHARE OF pg NOWAIT;
  EXCEPTION WHEN lock_not_available THEN RETURN NULL;
  END;
 END IF;
 instante:=clock_timestamp();
 motivo:=magika_private.marcos_bloqueio(o,OLD,instante);
 IF NEW.status='processando' AND (motivo IS NOT NULL OR instante<o.agendada_para OR clock_timestamp()>=o.encerra_em) THEN
  -- Suprimir o UPDATE garante que iniciar_envio_notificacao devolva false.
  RETURN NULL;
 END IF;
 IF NEW.status='falha' AND OLD.status='processando' AND (motivo IS NOT NULL OR NEW.agendada_para>=o.encerra_em) THEN
  NEW.status:='cancelada';
  NEW.ultimo_erro:=coalesce(motivo,'retentativa_fora_da_janela')||coalesce(': '||left(NEW.ultimo_erro,1900),'');
 END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE TRIGGER marcos_controlar_fila BEFORE UPDATE ON public.notificacoes
 FOR EACH ROW EXECUTE FUNCTION magika_private.marcos_controlar_fila();

CREATE OR REPLACE FUNCTION magika_private.marcos_auditar_fila()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF OLD.tipo='acesso_proximo_vencimento' AND EXISTS (
  SELECT 1 FROM magika_private.marcos_oportunidades o WHERE o.notificacao_id=OLD.id
 ) THEN
  INSERT INTO magika_private.marcos_oportunidades_historico(anterior,posterior)
  VALUES (jsonb_build_object('notificacao_id',OLD.id,'status',OLD.status,'tentativas',OLD.tentativas,
    'envio_iniciado_em',OLD.envio_iniciado_em,'ultimo_erro',OLD.ultimo_erro),
   jsonb_build_object('notificacao_id',NEW.id,'status',NEW.status,'tentativas',NEW.tentativas,
    'envio_iniciado_em',NEW.envio_iniciado_em,'ultimo_erro',NEW.ultimo_erro));
 END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE TRIGGER marcos_auditar_fila AFTER UPDATE OF status,envio_iniciado_em ON public.notificacoes
 FOR EACH ROW EXECUTE FUNCTION magika_private.marcos_auditar_fila();

-- A consulta do CRM expõe categorias de encerramento. Os detalhes de erros
-- operacionais permanecem na fila e na trilha privada de tentativas.
CREATE OR REPLACE FUNCTION magika_private.marcos_categoria_encerramento(p_motivo text)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
 SELECT CASE WHEN split_part(p_motivo,':',1) IN ('janela_encerrada','operacao_pausada',
  'programacao_obsoleta','retentativa_fora_da_janela','aviso_legado','limite_tentativas','sem_precedencia_aprovada')
  THEN split_part(p_motivo,':',1) ELSE 'cancelada_na_fila' END
$$;

CREATE OR REPLACE FUNCTION magika_private.marcos_materializar(p_agora timestamptz)
RETURNS bigint LANGUAGE plpgsql SET search_path TO '' AS $$
DECLARE p_dia date:=(p_agora AT TIME ZONE 'America/Sao_Paulo')::date;
 d record; o magika_private.marcos_oportunidades; n public.notificacoes;
 v_modo text; v_estado text; v_motivo text; v_quantidade bigint:=0; v_id uuid; v_dados jsonb;
BEGIN
 PERFORM pg_advisory_xact_lock(805,51);
 SELECT modo INTO STRICT v_modo FROM magika_private.marcos_operacao WHERE unico;
 IF v_modo='legado' THEN RETURN 0; END IF;

 IF v_modo='marcos' THEN
 FOR d IN SELECT * FROM magika_private.marcos_decidir_operacao(p_dia,p_agora) LOOP
  SELECT * INTO o FROM magika_private.marcos_oportunidades
   WHERE aluno_id=d.aluno_id AND grupo_id=d.grupo_id AND dia=p_dia FOR UPDATE;
  SELECT * INTO n FROM public.notificacoes WHERE id=o.notificacao_id FOR UPDATE;
  IF n.envio_iniciado_em IS NOT NULL OR n.status IN ('enviada','resultado_indeterminado','processando')
   OR (o.estado='encerrada' AND o.motivo IS DISTINCT FROM 'programacao_obsoleta') THEN CONTINUE; END IF;

  v_estado:='materializada';
  v_motivo:=NULL;
  IF EXISTS (
   SELECT 1 FROM public.notificacoes l WHERE magika_private.marcos_legacy(l)
    AND l.aluno_id=d.aluno_id AND l.grupo_id=d.grupo_id
    AND (l.status='resultado_indeterminado' OR (l.status='enviada'
     AND (coalesce(l.enviada_em,l.envio_iniciado_em,l.agendada_para) AT TIME ZONE 'America/Sao_Paulo')::date=p_dia))
  ) THEN v_estado:='encerrada'; v_motivo:='aviso_legado';
  ELSIF p_agora>=least(d.fim,coalesce(o.encerra_em,d.fim)) OR d.previsto>=d.fim THEN
   v_estado:='encerrada'; v_motivo:='janela_encerrada';
  ELSIF d.marco_id IS NULL THEN v_estado:='conflito'; v_motivo:='sem_precedencia_aprovada';
  ELSIF n.tentativas>=5 THEN v_estado:='encerrada'; v_motivo:='limite_tentativas';
  END IF;

  v_id:=n.id;
  IF v_estado='materializada' THEN
   v_dados:=jsonb_build_object('marco_id',d.marco_id,'dia_civil',p_dia,
    'termina_em',d.vencimento,'decisao_marcos',d.decisao);
   IF v_id IS NULL THEN
    INSERT INTO public.notificacoes(aluno_id,grupo_id,periodo_acesso_id,tipo,canal,status,
      chave_evento,mensagem,dados,agendada_para)
    VALUES(d.aluno_id,d.grupo_id,d.periodo_id,'acesso_proximo_vencimento','whatsapp','pendente',
      'marco_notificacao:'||d.aluno_id||':'||d.grupo_id||':'||p_dia,d.mensagem,v_dados,d.previsto)
    RETURNING id INTO v_id;
    v_quantidade:=v_quantidade+1;
   ELSIF n.periodo_acesso_id IS DISTINCT FROM d.periodo_id OR n.mensagem IS DISTINCT FROM d.mensagem
      OR n.dados IS DISTINCT FROM v_dados OR o.agendada_para IS DISTINCT FROM d.previsto
      OR (n.status='cancelada' AND n.ultimo_erro IN ('programacao_obsoleta','sem_precedencia_aprovada')) THEN
    UPDATE public.notificacoes SET periodo_acesso_id=d.periodo_id,mensagem=d.mensagem,dados=v_dados,
      agendada_para=CASE WHEN n.status='falha' THEN greatest(n.agendada_para,d.previsto) ELSE d.previsto END,
      status=CASE WHEN n.status='cancelada' AND n.ultimo_erro IN ('programacao_obsoleta','sem_precedencia_aprovada') THEN 'pendente' ELSE n.status END,
      updated_at=clock_timestamp()
    WHERE id=v_id;
   END IF;
  ELSIF n.status IN ('pendente','falha') THEN
   UPDATE public.notificacoes SET status='cancelada',ultimo_erro=v_motivo,updated_at=clock_timestamp() WHERE id=v_id;
  END IF;

  INSERT INTO magika_private.marcos_oportunidades AS atual
   (aluno_id,grupo_id,dia,inicio_cobertura,vencimento,marco_id,agendada_para,encerra_em,estado,motivo,decisao,notificacao_id)
  VALUES(d.aluno_id,d.grupo_id,p_dia,d.inicio,d.vencimento,d.marco_id,d.previsto,d.fim,v_estado,v_motivo,d.decisao,v_id)
  ON CONFLICT (aluno_id,grupo_id,dia) DO UPDATE SET
   inicio_cobertura=EXCLUDED.inicio_cobertura,vencimento=EXCLUDED.vencimento,marco_id=EXCLUDED.marco_id,
   agendada_para=EXCLUDED.agendada_para,encerra_em=EXCLUDED.encerra_em,estado=EXCLUDED.estado,
   motivo=EXCLUDED.motivo,decisao=EXCLUDED.decisao,notificacao_id=EXCLUDED.notificacao_id,atualizado_em=clock_timestamp()
  WHERE (atual.inicio_cobertura,atual.vencimento,atual.marco_id,atual.agendada_para,atual.encerra_em,
    atual.estado,atual.motivo,atual.decisao,atual.notificacao_id) IS DISTINCT FROM
   (EXCLUDED.inicio_cobertura,EXCLUDED.vencimento,EXCLUDED.marco_id,EXCLUDED.agendada_para,EXCLUDED.encerra_em,
    EXCLUDED.estado,EXCLUDED.motivo,EXCLUDED.decisao,EXCLUDED.notificacao_id);
 END LOOP;

 -- Guarda a próxima oportunidade conhecida sem inserir notificações futuras.
 -- Um retorno após um dia inteiro de indisponibilidade encerra esta previsão.
 INSERT INTO magika_private.marcos_oportunidades
  (aluno_id,grupo_id,dia,inicio_cobertura,vencimento,marco_id,agendada_para,encerra_em,estado,decisao)
 SELECT a.aluno_id,a.grupo_id,p_dia+1,a.inicio,a.vencimento,a.marco_id,a.previsto,a.fim,'prevista',a.decisao
 FROM magika_private.marcos_decidir_operacao(p_dia+1,p_agora) a
 ON CONFLICT (aluno_id,grupo_id,dia) DO UPDATE SET
  inicio_cobertura=EXCLUDED.inicio_cobertura,vencimento=EXCLUDED.vencimento,marco_id=EXCLUDED.marco_id,
  agendada_para=EXCLUDED.agendada_para,encerra_em=EXCLUDED.encerra_em,decisao=EXCLUDED.decisao,
  atualizado_em=clock_timestamp()
 WHERE marcos_oportunidades.estado='prevista'
  AND (marcos_oportunidades.inicio_cobertura,marcos_oportunidades.vencimento,marcos_oportunidades.marco_id,
   marcos_oportunidades.agendada_para,marcos_oportunidades.encerra_em,marcos_oportunidades.decisao)
  IS DISTINCT FROM (EXCLUDED.inicio_cobertura,EXCLUDED.vencimento,EXCLUDED.marco_id,
   EXCLUDED.agendada_para,EXCLUDED.encerra_em,EXCLUDED.decisao);
 END IF;

 FOR d IN
  SELECT x.* FROM magika_private.marcos_oportunidades x
  LEFT JOIN public.notificacoes q ON q.id=x.notificacao_id
  WHERE x.estado IN ('prevista','materializada','conflito')
    AND (q.id IS NULL OR (q.status IN ('pendente','falha','cancelada','processando') AND q.envio_iniciado_em IS NULL))
 LOOP
  SELECT * INTO n FROM public.notificacoes WHERE id=d.notificacao_id FOR UPDATE SKIP LOCKED;
  IF d.notificacao_id IS NOT NULL AND (NOT FOUND OR n.envio_iniciado_em IS NOT NULL
    OR n.status NOT IN ('pendente','falha','cancelada','processando')) THEN CONTINUE; END IF;
  IF d.dia<p_dia OR p_agora>=d.encerra_em THEN v_motivo:='janela_encerrada';
  ELSIF v_modo='pausado' THEN v_motivo:=NULL;
  ELSIF d.estado='prevista' AND d.dia=p_dia THEN v_motivo:='programacao_obsoleta';
  ELSIF n.status='cancelada' AND d.estado<>'conflito' THEN v_motivo:=magika_private.marcos_categoria_encerramento(n.ultimo_erro);
  ELSIF n.id IS NOT NULL AND d.estado<>'conflito' THEN
   v_motivo:=magika_private.marcos_bloqueio(
     (SELECT x FROM magika_private.marcos_oportunidades x WHERE x.notificacao_id=n.id),n,p_agora);
  ELSE v_motivo:=NULL;
  END IF;
  IF v_motivo IS NOT NULL THEN
   UPDATE public.notificacoes SET status='cancelada',ultimo_erro=v_motivo,worker_id=NULL,
    lease_token=NULL,lease_expires_at=NULL,updated_at=clock_timestamp()
   WHERE id=n.id AND status<>'cancelada';
   UPDATE magika_private.marcos_oportunidades SET estado='encerrada',motivo=v_motivo,atualizado_em=clock_timestamp()
   WHERE aluno_id=d.aluno_id AND grupo_id=d.grupo_id AND dia=d.dia;
  END IF;
 END LOOP;
 RETURN v_quantidade;
END $$;

CREATE OR REPLACE FUNCTION magika_private.marcos_gerar_proximidade()
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_modo text;
BEGIN
 PERFORM pg_advisory_xact_lock(805,51);
 SELECT modo INTO STRICT v_modo FROM magika_private.marcos_operacao WHERE unico;
 IF v_modo='legado' THEN RETURN NULL; END IF;
 RETURN magika_private.marcos_materializar(clock_timestamp());
END $$;

-- Mantém ACL, proprietário, assinatura e os outros dois geradores existentes.
DO $migration$
DECLARE original text; inicio integer; fim integer; marcador text:='  get diagnostics v_proximos = row_count;';
BEGIN
 SELECT pg_get_functiondef('public.gerar_notificacoes_automaticas()'::regprocedure) INTO original;
 inicio:=strpos(original,'  insert into public.notificacoes (');
 fim:=strpos(original,marcador);
 IF strpos(original,'magika_private.marcos_gerar_proximidade()')>0 THEN RETURN; END IF;
 IF inicio=0 OR fim<=inicio OR strpos(substr(original,inicio,fim-inicio),'''acesso_proximo_vencimento:''')=0 THEN
  RAISE EXCEPTION 'Gerador automático incompatível com a transição M08';
 END IF;
 EXECUTE left(original,inicio-1)||E'  v_proximos := magika_private.marcos_gerar_proximidade();\n  if v_proximos is null then\n'||
  substr(original,inicio,fim+length(marcador)-inicio)||E'\n  end if;'||substr(original,fim+length(marcador));
END $migration$;

CREATE OR REPLACE FUNCTION public.crm_marcos_notificacao_operacao(p_dia date)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE hoje date:=(clock_timestamp() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
 PERFORM magika_private.marco_notificacao_autor(false);
 IF p_dia IS NULL OR p_dia NOT BETWEEN hoje-365 AND hoje THEN
  RAISE EXCEPTION 'Data da operação fora do intervalo' USING ERRCODE='22023';
 END IF;
 RETURN jsonb_build_object('modo',(SELECT modo FROM magika_private.marcos_operacao WHERE unico),
  'oportunidades',COALESCE((
   SELECT jsonb_agg(to_jsonb(agregado) ORDER BY horario,marco_id,estado,motivo)
   FROM (
    SELECT o.marco_id,m.nome AS marco_nome,o.agendada_para AS horario,
     o.encerra_em,CASE WHEN n.status='cancelada' THEN 'encerrada'
      WHEN n.status IN ('enviada','resultado_indeterminado') THEN n.status
      WHEN o.estado='materializada' THEN n.status ELSE o.estado END AS estado,
     coalesce(o.motivo,CASE WHEN n.status='cancelada' THEN magika_private.marcos_categoria_encerramento(n.ultimo_erro) END) AS motivo,
     o.decisao,count(*) AS acessos
    FROM magika_private.marcos_oportunidades o LEFT JOIN public.notificacoes n ON n.id=o.notificacao_id
    LEFT JOIN magika_private.marcos_notificacao m ON m.id=o.marco_id
    WHERE o.dia=p_dia GROUP BY 1,2,3,4,5,6,7
   ) agregado
  ),'[]'::jsonb));
END $$;

REVOKE ALL ON FUNCTION magika_private.marcos_candidatos_operacionais(date,timestamptz,uuid,uuid),
 magika_private.marcos_decidir_operacao(date,timestamptz,uuid,uuid),
 magika_private.marcos_legacy(public.notificacoes),magika_private.marcos_mudar_modo(text),
 magika_private.marcos_bloqueio(magika_private.marcos_oportunidades,public.notificacoes,timestamptz),
 magika_private.marcos_controlar_fila(),magika_private.marcos_auditar_fila(),
 magika_private.marcos_categoria_encerramento(text),magika_private.marcos_materializar(timestamptz),
 magika_private.marcos_gerar_proximidade(),public.crm_marcos_notificacao_operacao(date)
 FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION magika_private.marcos_gerar_proximidade() TO service_role;
DO $$
DECLARE dono name;
BEGIN
 SELECT pg_get_userbyid(proowner) INTO STRICT dono FROM pg_proc
 WHERE oid='public.gerar_notificacoes_automaticas()'::regprocedure;
 EXECUTE format('GRANT EXECUTE ON FUNCTION magika_private.marcos_gerar_proximidade() TO %I',dono);
END $$;
GRANT EXECUTE ON FUNCTION public.crm_marcos_notificacao_operacao(date) TO authenticated;

COMMIT;
