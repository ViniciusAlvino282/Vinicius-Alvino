BEGIN;

DO $guard$
BEGIN
 IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' THEN
  RAISE EXCEPTION 'Candidato administrativo restrito a banco descartavel';
 END IF;
END $guard$;

CREATE TABLE magika_private.auditoria_operacoes_administrativas (
 pedido uuid PRIMARY KEY,
 ator uuid NOT NULL,
 sessao uuid NOT NULL,
 perfil text NOT NULL CHECK (perfil IN ('administrador','operador')),
 acao text NOT NULL,
 alvo uuid NOT NULL,
 entrada_hash bytea NOT NULL,
 anterior jsonb,
 resultado jsonb NOT NULL,
 justificativa text,
 criado_em timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE magika_private.auditoria_operacoes_administrativas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON magika_private.auditoria_operacoes_administrativas FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION magika_private.autorizar_operacao_administrativa(p_admin boolean)
RETURNS text LANGUAGE plpgsql SET search_path='' AS $func$
DECLARE
 v_claims jsonb:=nullif(current_setting('request.jwt.claims',true),'')::jsonb;
 v_sessao text:=v_claims->>'session_id';
 v_perfil text;
BEGIN
 IF auth.uid() IS NULL OR v_claims->>'role' IS DISTINCT FROM 'authenticated'
    OR coalesce(v_claims->>'exp','') !~ '^[0-9]{1,12}$'
    OR v_sessao IS NULL OR v_sessao !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' THEN
  RAISE EXCEPTION 'Sessão administrativa inativa' USING ERRCODE='42501';
 END IF;
 IF to_timestamp((v_claims->>'exp')::double precision)<=clock_timestamp() THEN
  RAISE EXCEPTION 'Sessão administrativa expirada' USING ERRCODE='42501';
 END IF;
 PERFORM 1 FROM auth.sessions s WHERE s.id=v_sessao::uuid AND s.user_id=auth.uid()
  AND (s.not_after IS NULL OR s.not_after>clock_timestamp()) FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Sessão administrativa inativa' USING ERRCODE='42501'; END IF;
 SELECT perfil INTO v_perfil FROM magika_private.usuarios_perfis
  WHERE usuario_id=auth.uid() AND ativo FOR SHARE;
 IF v_perfil IS DISTINCT FROM magika_private.perfil()
    OR coalesce(v_perfil,'') NOT IN ('administrador','operador') OR (p_admin AND v_perfil<>'administrador') THEN
  RAISE EXCEPTION 'Operação administrativa não autorizada' USING ERRCODE='42501';
 END IF;
 RETURN v_perfil;
END $func$;

CREATE FUNCTION magika_private.editar_aluno_administrativo(p_dados jsonb)
RETURNS TABLE(alvo uuid, anterior jsonb, resultado jsonb)
LANGUAGE plpgsql SET search_path='' AS $func$
DECLARE
 v_aluno public.alunos%ROWTYPE;
 v_id uuid:=(p_dados->>'id')::uuid;
 v_nome text:=regexp_replace(btrim(p_dados->>'nome'),'[[:space:]]+',' ','g');
 v_email text:=nullif(lower(btrim(p_dados->>'email')),'');
 v_telefone text:=nullif(btrim(p_dados->>'telefone'),'');
 v_obs text:=nullif(btrim(p_dados->>'observacoes'),'');
 v_jid text;
BEGIN
 IF coalesce(char_length(v_nome),0) NOT BETWEEN 1 AND 180 OR char_length(v_email)>254
    OR (v_email IS NOT NULL AND v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$')
    OR char_length(v_obs)>2000 THEN
  RAISE EXCEPTION 'Dados do aluno inválidos' USING ERRCODE='22023';
 END IF;
 IF v_telefone IS NOT NULL THEN
  v_jid:=public.pn_cadastrado_elegivel(v_telefone);
  IF v_jid IS NULL THEN RAISE EXCEPTION 'Informe telefone com DDI' USING ERRCODE='22023'; END IF;
  v_telefone:='+'||split_part(v_jid,'@',1);
 END IF;
 -- Uma trava também serializa a verificação de unicidade sobre os cadastros legados.
 PERFORM pg_advisory_xact_lock(991027012);
 IF v_id IS NOT NULL THEN
  SELECT * INTO v_aluno FROM public.alunos WHERE id=v_id AND execucao_integracao_id IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Aluno não encontrado' USING ERRCODE='PT404'; END IF;
  IF (SELECT xmin::text FROM public.alunos WHERE id=v_id) IS DISTINCT FROM (p_dados->>'versao') THEN
   RAISE EXCEPTION 'Aluno alterado em outra sessão. Atualize a lista.' USING ERRCODE='PT412';
  END IF;
  anterior:=jsonb_build_object('nome',v_aluno.nome,'email',v_aluno.email,'telefone',v_aluno.telefone,'observacoes',v_aluno.observacoes);
  IF public.pn_cadastrado_elegivel(v_aluno.telefone) IS DISTINCT FROM v_jid AND (
   EXISTS (SELECT 1 FROM public.participacoes_grupo WHERE aluno_id=v_id AND status IN ('membro','remocao_pendente'))
   OR EXISTS (SELECT 1 FROM public.operacoes_grupo_whatsapp WHERE aluno_id=v_id
    AND status IN ('pendente','processando','falha','indeterminada'))
   OR EXISTS (SELECT 1 FROM public.periodos_acesso WHERE aluno_id=v_id AND status IN ('ativo','agendado') AND termina_em>clock_timestamp())
  ) THEN RAISE EXCEPTION 'Telefone associado a acesso ou operação de grupo' USING ERRCODE='PT409'; END IF;
 END IF;
 IF EXISTS (SELECT 1 FROM public.alunos a WHERE a.id IS DISTINCT FROM v_id AND a.execucao_integracao_id IS NULL AND
          (lower(btrim(a.email))=v_email OR public.pn_cadastrado_elegivel(a.telefone)=v_jid)) THEN
  RAISE EXCEPTION 'Já existe aluno com esse e-mail ou telefone' USING ERRCODE='23505';
 END IF;
 IF v_id IS NULL THEN
  INSERT INTO public.alunos(nome,email,telefone,observacoes) VALUES(v_nome,v_email,v_telefone,v_obs) RETURNING * INTO v_aluno;
 ELSE
  UPDATE public.alunos SET nome=v_nome,email=v_email,telefone=v_telefone,observacoes=v_obs,updated_at=clock_timestamp()
   WHERE id=v_id RETURNING * INTO v_aluno;
 END IF;
 alvo:=v_aluno.id;
 resultado:=jsonb_build_object('id',alvo,'nome',v_aluno.nome,'email',v_aluno.email,'telefone',v_aluno.telefone,'observacoes',v_aluno.observacoes);
 RETURN NEXT;
END $func$;

CREATE FUNCTION magika_private.registrar_pagamento_administrativo(p_dados jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $func$
DECLARE
 v_aluno uuid:=(p_dados->>'aluno_id')::uuid;
 v_matricula uuid:=(p_dados->>'matricula_id')::uuid;
 v_produto public.produtos%ROWTYPE;
 v_turma public.turmas%ROWTYPE;
 v_pagamento public.pagamentos%ROWTYPE;
 v_referencia text:=upper(btrim(p_dados->>'referencia'));
 v_valor numeric:=(p_dados->>'valor')::numeric;
BEGIN
 IF coalesce(char_length(v_referencia),0) NOT BETWEEN 1 AND 120 OR v_valor IS NULL OR
    NOT(v_valor>0 AND v_valor<=9999999999.99 AND v_valor=round(v_valor,2)) THEN
  RAISE EXCEPTION 'Informe referência e valor positivo com até duas casas decimais' USING ERRCODE='22023';
 END IF;
 PERFORM 1 FROM public.alunos WHERE id=v_aluno AND execucao_integracao_id IS NULL FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Aluno não encontrado' USING ERRCODE='PT404'; END IF;
 SELECT * INTO v_produto FROM public.produtos WHERE id=(p_dados->>'produto_id')::uuid AND ativo
  AND tipo='matricula_turma' AND duracao_dias>0 AND execucao_integracao_id IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Produto de matrícula ativo não encontrado' USING ERRCODE='PT404'; END IF;
 IF v_valor<>v_produto.preco THEN RAISE EXCEPTION 'Valor diferente do preço cadastrado' USING ERRCODE='22023'; END IF;
 SELECT * INTO v_turma FROM public.turmas WHERE id=v_produto.turma_id AND curso_id=v_produto.curso_id
  AND execucao_integracao_id IS NULL AND status IN ('planejada','ativa') AND inicio_em IS NOT NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Turma do produto indisponível ou sem início oficial' USING ERRCODE='22023'; END IF;
 IF v_matricula IS NULL THEN
  SELECT id INTO v_matricula FROM public.matriculas
   WHERE aluno_id=v_aluno AND turma_id=v_turma.id AND status IN ('solicitada','ativa','suspensa')
     AND execucao_integracao_id IS NULL ORDER BY created_at DESC,id LIMIT 1 FOR UPDATE;
 END IF;
 IF v_matricula IS NULL THEN
  INSERT INTO public.matriculas(aluno_id,curso_id,turma_id,produto_id,data_matricula)
   VALUES(v_aluno,v_turma.curso_id,v_turma.id,v_produto.id,(clock_timestamp() AT TIME ZONE v_turma.fuso_horario)::date)
   RETURNING id INTO v_matricula;
 ELSE
  PERFORM 1 FROM public.matriculas WHERE id=v_matricula AND aluno_id=v_aluno AND curso_id=v_turma.curso_id
   AND turma_id=v_turma.id AND produto_id=v_produto.id AND status='solicitada' AND execucao_integracao_id IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Matrícula solicitada incompatível com aluno, turma ou produto' USING ERRCODE='22023'; END IF;
 END IF;
 IF EXISTS (SELECT 1 FROM public.pagamentos WHERE matricula_id=v_matricula AND status IN ('pendente','aprovado')) THEN
  RAISE EXCEPTION 'A matrícula já tem pagamento pendente ou aprovado' USING ERRCODE='23505';
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('manual:'||v_referencia,0));
 IF EXISTS (SELECT 1 FROM public.pagamentos WHERE provedor='manual' AND upper(btrim(referencia_externa))=v_referencia) THEN
  RAISE EXCEPTION 'Referência de pagamento manual já registrada' USING ERRCODE='23505';
 END IF;
 INSERT INTO public.pagamentos(aluno_id,produto_id,matricula_id,valor,provedor,referencia_externa,duracao_dias_contratada)
  VALUES(v_aluno,v_produto.id,v_matricula,v_valor,'manual',v_referencia,v_produto.duracao_dias)
  RETURNING * INTO v_pagamento;
 RETURN to_jsonb(v_pagamento)-'execucao_integracao_id';
END $func$;

CREATE FUNCTION magika_private.validar_ativacao_administrativa(p_pagamento public.pagamentos)
RETURNS public.matriculas LANGUAGE plpgsql SET search_path='' AS $func$
DECLARE
 v_matricula public.matriculas%ROWTYPE;
 v_turma public.turmas%ROWTYPE;
BEGIN
 SELECT * INTO v_matricula FROM public.matriculas WHERE id=p_pagamento.matricula_id
  AND aluno_id=p_pagamento.aluno_id AND produto_id=p_pagamento.produto_id AND execucao_integracao_id IS NULL FOR UPDATE;
 IF NOT FOUND OR v_matricula.status NOT IN ('solicitada','suspensa') THEN
  RAISE EXCEPTION 'Matrícula inelegível para primeira ativação' USING ERRCODE='PT409';
 END IF;
 SELECT * INTO v_turma FROM public.turmas WHERE id=v_matricula.turma_id AND curso_id=v_matricula.curso_id
  AND status IN ('planejada','ativa') AND inicio_em IS NOT NULL AND execucao_integracao_id IS NULL FOR SHARE;
 IF NOT FOUND OR p_pagamento.valor<=0 OR coalesce(p_pagamento.duracao_dias_contratada,0)<=0 OR
   (((v_turma.inicio_em AT TIME ZONE v_turma.fuso_horario)+make_interval(days=>p_pagamento.duracao_dias_contratada))
     AT TIME ZONE v_turma.fuso_horario)<=clock_timestamp() THEN
  RAISE EXCEPTION 'Turma ou vigência contratada incompatível com a ativação' USING ERRCODE='PT409';
 END IF;
 PERFORM 1 FROM public.produtos WHERE id=p_pagamento.produto_id AND curso_id=v_turma.curso_id AND turma_id=v_turma.id
  AND tipo='matricula_turma' AND execucao_integracao_id IS NULL FOR SHARE;
 IF NOT FOUND OR EXISTS (SELECT 1 FROM public.periodos_acesso WHERE matricula_id=v_matricula.id)
    OR EXISTS (SELECT 1 FROM public.operacoes_grupo_whatsapp WHERE matricula_id=v_matricula.id AND acao='adicionar') THEN
  RAISE EXCEPTION 'Produto incompatível ou matrícula já tem histórico de concessão' USING ERRCODE='PT409';
 END IF;
 RETURN v_matricula;
END $func$;

CREATE FUNCTION magika_private.solicitar_remocao_administrativa(p_dados jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $func$
DECLARE
 v_aluno uuid:=(p_dados->>'aluno_id')::uuid;
 v_turma uuid:=(p_dados->>'turma_id')::uuid;
 v_grupo uuid:=(p_dados->>'grupo_id')::uuid;
 v_part public.participacoes_grupo%ROWTYPE;
 v_operacao public.operacoes_grupo_whatsapp%ROWTYPE;
 v_matricula uuid;
BEGIN
 IF v_aluno IS NULL OR v_turma IS NULL OR v_grupo IS NULL THEN
  RAISE EXCEPTION 'Informe aluno, turma e grupo' USING ERRCODE='22023';
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(v_aluno::text||':'||v_grupo::text,0));
 PERFORM 1 FROM public.turmas_grupos_whatsapp tg JOIN public.grupos_whatsapp g ON g.id=tg.grupo_whatsapp_id
  WHERE tg.turma_id=v_turma AND tg.grupo_whatsapp_id=v_grupo AND tg.ativo AND g.ativo AND g.autorizado
   AND g.disponivel_no_whatsapp AND g.modo_operacao='operacao_controlada' AND right(g.whatsapp_group_id,5)='@g.us'
   AND tg.execucao_integracao_id IS NULL AND g.execucao_integracao_id IS NULL FOR SHARE OF tg,g;
 IF NOT FOUND THEN RAISE EXCEPTION 'Grupo autorizado da turma não encontrado' USING ERRCODE='PT404'; END IF;
 SELECT m.id INTO v_matricula FROM public.matriculas m JOIN public.periodos_acesso p ON p.matricula_id=m.id
  JOIN public.alunos a ON a.id=m.aluno_id
  WHERE m.turma_id=v_turma AND m.aluno_id=v_aluno AND p.aluno_id=v_aluno AND p.grupo_id=v_grupo
   AND m.execucao_integracao_id IS NULL AND p.execucao_integracao_id IS NULL AND a.execucao_integracao_id IS NULL
   AND public.pn_cadastrado_elegivel(a.telefone) IS NOT NULL
   AND p.status IN ('ativo','vencido') AND p.termina_em<=clock_timestamp()
  ORDER BY p.termina_em DESC,p.id LIMIT 1;
 IF NOT FOUND OR EXISTS (
  SELECT 1 FROM public.periodos_acesso WHERE aluno_id=v_aluno AND grupo_id=v_grupo
   AND status IN ('ativo','agendado') AND termina_em>clock_timestamp() AND execucao_integracao_id IS NULL
 ) OR EXISTS (
  SELECT 1 FROM public.operacoes_grupo_whatsapp WHERE aluno_id=v_aluno AND grupo_id=v_grupo
   AND acao='adicionar' AND status IN ('pendente','processando','falha','indeterminada') AND execucao_integracao_id IS NULL
 ) THEN RAISE EXCEPTION 'Remoção exige acesso vencido e ausência de concessão concorrente' USING ERRCODE='PT409'; END IF;
 SELECT * INTO v_part FROM public.participacoes_grupo WHERE aluno_id=v_aluno AND grupo_id=v_grupo
  AND execucao_integracao_id IS NULL ORDER BY created_at DESC,id DESC LIMIT 1 FOR UPDATE;
 IF NOT FOUND OR v_part.status NOT IN ('membro','remocao_pendente') THEN
  RAISE EXCEPTION 'Participação inelegível para remoção' USING ERRCODE='PT409';
 END IF;
 IF EXISTS (SELECT 1 FROM public.operacoes_grupo_whatsapp WHERE aluno_id=v_aluno AND grupo_id=v_grupo
    AND acao='remover' AND status IN ('pendente','processando','falha','indeterminada') AND execucao_integracao_id IS NULL) THEN
  RAISE EXCEPTION 'Já existe remoção em andamento' USING ERRCODE='23505';
 END IF;
 UPDATE public.participacoes_grupo SET status='remocao_pendente' WHERE id=v_part.id;
 INSERT INTO public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,status)
  VALUES(v_aluno,v_grupo,'remover','pendente') RETURNING * INTO v_operacao;
 RETURN jsonb_build_object('id',v_operacao.id,'aluno_id',v_aluno,'turma_id',v_turma,
  'grupo_id',v_grupo,'matricula_id',v_matricula,'status',v_operacao.status);
END $func$;

CREATE FUNCTION magika_private.editar_turma_administrativa(p_dados jsonb)
RETURNS TABLE(alvo uuid, anterior jsonb, resultado jsonb)
LANGUAGE plpgsql SET search_path='' AS $func$
DECLARE
 v_turma public.turmas%ROWTYPE;
 v_id uuid:=(p_dados->>'id')::uuid;
 v_curso uuid:=(p_dados->>'curso_id')::uuid;
 v_nome text:=regexp_replace(btrim(p_dados->>'nome'),'[[:space:]]+',' ','g');
 v_local timestamp;
 v_fim date;
 v_inicio timestamptz;
BEGIN
 IF coalesce(char_length(v_nome),0) NOT BETWEEN 1 AND 180 OR v_curso IS NULL
    OR coalesce(p_dados->>'inicio_local','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}(:[0-9]{2})?$'
    OR (nullif(p_dados->>'data_fim','') IS NOT NULL AND p_dados->>'data_fim' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$') THEN
  RAISE EXCEPTION 'Informe curso, nome, data e hora oficiais da turma' USING ERRCODE='22023';
 END IF;
 v_local:=(p_dados->>'inicio_local')::timestamp;
 v_fim:=nullif(p_dados->>'data_fim','')::date;
 v_inicio:=v_local AT TIME ZONE 'America/Sao_Paulo';
 IF v_fim<v_local::date OR (v_inicio AT TIME ZONE 'America/Sao_Paulo')<>v_local THEN
  RAISE EXCEPTION 'Datas da turma inválidas' USING ERRCODE='22023';
 END IF;
 PERFORM 1 FROM public.cursos WHERE id=v_curso AND ativo AND execucao_integracao_id IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Curso ativo não encontrado' USING ERRCODE='PT404'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('crm-turma:'||v_curso::text,0));
 IF v_id IS NOT NULL THEN
  SELECT * INTO v_turma FROM public.turmas WHERE id=v_id AND execucao_integracao_id IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Turma não encontrada' USING ERRCODE='PT404'; END IF;
  IF (SELECT xmin::text FROM public.turmas WHERE id=v_id) IS DISTINCT FROM (p_dados->>'versao') THEN
   RAISE EXCEPTION 'Turma alterada em outra sessão. Atualize a lista.' USING ERRCODE='PT412';
  END IF;
  anterior:=to_jsonb(v_turma);
  IF (v_turma.curso_id,v_turma.inicio_em,v_turma.data_fim,v_turma.fuso_horario) IS DISTINCT FROM
     (v_curso,v_inicio,v_fim,'America/Sao_Paulo'::text) AND (
   EXISTS (SELECT 1 FROM public.matriculas WHERE turma_id=v_id)
   OR EXISTS (SELECT 1 FROM public.turmas_grupos_whatsapp WHERE turma_id=v_id)
   OR (v_turma.curso_id<>v_curso AND EXISTS (SELECT 1 FROM public.produtos WHERE turma_id=v_id))
  ) THEN RAISE EXCEPTION 'Turma com vínculos comerciais ou de grupo. Edite apenas o nome.' USING ERRCODE='PT409'; END IF;
 END IF;
 IF EXISTS (SELECT 1 FROM public.turmas WHERE curso_id=v_curso AND id IS DISTINCT FROM v_id
    AND execucao_integracao_id IS NULL AND lower(btrim(nome))=lower(v_nome) AND inicio_em=v_inicio) THEN
  RAISE EXCEPTION 'Já existe turma com esse nome e início oficial no curso' USING ERRCODE='23505';
 END IF;
 IF v_id IS NULL THEN
  INSERT INTO public.turmas(curso_id,nome,data_inicio,data_fim,inicio_em,fuso_horario)
   VALUES(v_curso,v_nome,v_local::date,v_fim,v_inicio,'America/Sao_Paulo') RETURNING * INTO v_turma;
 ELSE
  UPDATE public.turmas SET curso_id=v_curso,nome=v_nome,data_inicio=v_local::date,data_fim=v_fim,
   inicio_em=v_inicio,fuso_horario='America/Sao_Paulo' WHERE id=v_id RETURNING * INTO v_turma;
 END IF;
 alvo:=v_turma.id;
 resultado:=to_jsonb(v_turma)-'execucao_integracao_id';
 RETURN NEXT;
END $func$;

CREATE FUNCTION public.crm_executar_operacao_administrativa(p_acao text,p_pedido uuid,p_payload text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $func$
DECLARE
 v_perfil text;
 v_alvo uuid;
 v_anterior jsonb;
 v_resultado jsonb;
 v_hash bytea;
 v_existente magika_private.auditoria_operacoes_administrativas%ROWTYPE;
 v_pagamento public.pagamentos%ROWTYPE;
 v_matricula public.matriculas%ROWTYPE;
 v_justificativa text;
 p_dados jsonb;
BEGIN
 v_perfil:=magika_private.autorizar_operacao_administrativa(p_acao IN ('aprovar_pagamento','ativar_matricula'));
 IF p_pedido IS NULL OR p_payload IS NULL OR octet_length(p_payload)>10000
    OR coalesce(p_acao,'') NOT IN ('cadastrar_aluno','editar_aluno','cadastrar_turma','editar_turma','registrar_pagamento',
     'aprovar_pagamento','ativar_matricula','solicitar_remocao') THEN
  RAISE EXCEPTION 'Pedido administrativo inválido' USING ERRCODE='22023';
 END IF;
 p_dados:=p_payload::jsonb;
 IF jsonb_typeof(p_dados) IS DISTINCT FROM 'object' THEN
  RAISE EXCEPTION 'O pedido exige um objeto JSON' USING ERRCODE='22023';
 END IF;
 v_justificativa:=nullif(btrim(p_dados->>'justificativa'),'');
 IF (p_acao IN ('ativar_matricula','solicitar_remocao') AND coalesce(char_length(v_justificativa),0) NOT BETWEEN 10 AND 500)
    OR char_length(v_justificativa)>500 THEN
  RAISE EXCEPTION 'Informe justificativa entre 10 e 500 caracteres' USING ERRCODE='22023';
 END IF;
 v_hash:=sha256(convert_to(p_dados::text,'UTF8'));
 PERFORM pg_advisory_xact_lock(hashtextextended('crm-pedido:'||p_pedido::text,0));
 SELECT * INTO v_existente FROM magika_private.auditoria_operacoes_administrativas WHERE pedido=p_pedido;
 IF FOUND THEN
  IF (v_existente.ator,v_existente.acao,v_existente.entrada_hash) IS DISTINCT FROM (auth.uid(),p_acao,v_hash) THEN
   RAISE EXCEPTION 'Identificador já vinculado a outro pedido' USING ERRCODE='23505';
  END IF;
  RETURN v_existente.resultado;
 END IF;
 IF p_acao IN ('cadastrar_aluno','editar_aluno','cadastrar_turma','editar_turma') THEN
  IF (p_dados->>'id' IS NULL) IS DISTINCT FROM (p_acao IN ('cadastrar_aluno','cadastrar_turma')) THEN
   RAISE EXCEPTION 'Identificador incompatível com cadastro ou edição' USING ERRCODE='22023';
  END IF;
  IF p_acao IN ('cadastrar_aluno','editar_aluno') THEN
   SELECT a.alvo,a.anterior,a.resultado INTO v_alvo,v_anterior,v_resultado FROM magika_private.editar_aluno_administrativo(p_dados) a;
  ELSE
   SELECT a.alvo,a.anterior,a.resultado INTO v_alvo,v_anterior,v_resultado FROM magika_private.editar_turma_administrativa(p_dados) a;
  END IF;
 ELSIF p_acao='registrar_pagamento' THEN
  v_resultado:=magika_private.registrar_pagamento_administrativo(p_dados);
 ELSIF p_acao='solicitar_remocao' THEN
  v_resultado:=magika_private.solicitar_remocao_administrativa(p_dados);
 ELSE
  SELECT * INTO v_pagamento FROM public.pagamentos WHERE id=(p_dados->>'pagamento_id')::uuid
   AND execucao_integracao_id IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Pagamento não encontrado' USING ERRCODE='PT404'; END IF;
  IF p_acao='aprovar_pagamento' THEN
   IF v_pagamento.provedor<>'manual' OR NOT EXISTS (
    SELECT 1 FROM magika_private.auditoria_operacoes_administrativas WHERE acao='registrar_pagamento' AND alvo=v_pagamento.id
   ) THEN RAISE EXCEPTION 'Pagamento não pertence ao registro administrativo' USING ERRCODE='22023'; END IF;
   IF v_pagamento.status NOT IN ('pendente','aprovado') THEN
    RAISE EXCEPTION 'Estado não permite aprovação' USING ERRCODE='PT409';
   END IF;
   IF v_pagamento.status='aprovado' THEN RETURN to_jsonb(v_pagamento)-'execucao_integracao_id'; END IF;
   PERFORM magika_private.validar_ativacao_administrativa(v_pagamento);
   v_anterior:=to_jsonb(v_pagamento)-'execucao_integracao_id';
   UPDATE public.pagamentos SET status='aprovado',pago_em=clock_timestamp() WHERE id=v_pagamento.id
    RETURNING * INTO v_pagamento;
   v_resultado:=to_jsonb(v_pagamento)-'execucao_integracao_id';
  ELSE
   IF v_pagamento.status<>'aprovado' OR v_pagamento.pago_em IS NULL OR
      v_pagamento.matricula_id IS DISTINCT FROM (p_dados->>'matricula_id')::uuid THEN
    RAISE EXCEPTION 'Ativação exige pagamento aprovado da matrícula' USING ERRCODE='22023';
   END IF;
   v_matricula:=magika_private.validar_ativacao_administrativa(v_pagamento);
   v_anterior:=to_jsonb(v_matricula)-'execucao_integracao_id';
   PERFORM magika_private.processar_pagamento_de_matricula(v_pagamento);
   SELECT to_jsonb(m)-'execucao_integracao_id' INTO v_resultado FROM public.matriculas m WHERE id=v_matricula.id;
  END IF;
 END IF;
 v_alvo:=coalesce(v_alvo,(v_resultado->>'id')::uuid);
 INSERT INTO magika_private.auditoria_operacoes_administrativas
  (pedido,ator,sessao,perfil,acao,alvo,entrada_hash,anterior,resultado,justificativa)
  VALUES(p_pedido,auth.uid(),(current_setting('request.jwt.claims')::jsonb->>'session_id')::uuid,
   v_perfil,p_acao,v_alvo,v_hash,v_anterior,v_resultado,v_justificativa);
 RETURN v_resultado;
END $func$;

CREATE FUNCTION public.crm_listar_operacoes_administrativas(p_modulo text,p_busca text DEFAULT '')
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $func$
DECLARE
 v_busca text:=lower(btrim(coalesce(p_busca,'')));
 v_lista jsonb;
BEGIN
 PERFORM magika_private.autorizar_operacao_administrativa(false);
 IF char_length(v_busca)>180 THEN RAISE EXCEPTION 'Busca muito longa' USING ERRCODE='22023'; END IF;
 CASE p_modulo
 WHEN 'alunos' THEN
  SELECT jsonb_agg(to_jsonb(x)) INTO v_lista FROM (
   SELECT a.id,a.nome,a.email,a.telefone,a.observacoes,a.xmin::text AS versao FROM public.alunos a
    WHERE a.execucao_integracao_id IS NULL AND strpos(lower(concat_ws(' ',a.nome,a.email,a.telefone)),v_busca)>0
    ORDER BY a.nome,a.id LIMIT 200
  ) x;
 WHEN 'cursos' THEN
  SELECT jsonb_agg(to_jsonb(x)) INTO v_lista FROM (
   SELECT c.id,c.nome FROM public.cursos c WHERE c.ativo AND c.execucao_integracao_id IS NULL
    AND strpos(lower(c.nome),v_busca)>0 ORDER BY c.nome,c.id LIMIT 200
  ) x;
 WHEN 'turmas' THEN
  SELECT jsonb_agg(to_jsonb(x)) INTO v_lista FROM (
   SELECT t.id,t.curso_id,c.nome AS curso,t.nome,t.status,t.fuso_horario,
    to_char(t.inicio_em AT TIME ZONE t.fuso_horario,'YYYY-MM-DD"T"HH24:MI:SS') AS inicio_local,
    t.data_fim,t.xmin::text AS versao FROM public.turmas t JOIN public.cursos c ON c.id=t.curso_id
    WHERE t.execucao_integracao_id IS NULL AND c.execucao_integracao_id IS NULL
     AND strpos(lower(concat_ws(' ',t.nome,c.nome)),v_busca)>0 ORDER BY t.nome,t.id LIMIT 200
  ) x;
 WHEN 'produtos' THEN
  SELECT jsonb_agg(to_jsonb(x)) INTO v_lista FROM (
   SELECT p.id,p.nome,p.preco,t.nome AS turma FROM public.produtos p
    JOIN public.turmas t ON t.id=p.turma_id AND t.curso_id=p.curso_id
    WHERE p.ativo AND p.tipo='matricula_turma' AND p.duracao_dias>0 AND p.preco>0 AND p.execucao_integracao_id IS NULL
     AND t.execucao_integracao_id IS NULL AND t.status IN ('planejada','ativa') AND t.inicio_em IS NOT NULL
     AND strpos(lower(concat_ws(' ',p.nome,t.nome)),v_busca)>0 ORDER BY p.nome,p.id LIMIT 200
  ) x;
 WHEN 'pagamentos' THEN
  SELECT jsonb_agg(to_jsonb(x)) INTO v_lista FROM (
   SELECT p.id,p.status,p.provedor,p.valor,p.referencia_externa,p.created_at,p.pago_em,a.nome AS aluno,pr.nome AS produto,
    EXISTS(SELECT 1 FROM magika_private.auditoria_operacoes_administrativas au WHERE au.acao='registrar_pagamento' AND au.alvo=p.id) AS administrativo
   FROM public.pagamentos p JOIN public.alunos a ON a.id=p.aluno_id LEFT JOIN public.produtos pr ON pr.id=p.produto_id
    WHERE p.execucao_integracao_id IS NULL AND a.execucao_integracao_id IS NULL
     AND strpos(lower(concat_ws(' ',a.nome,p.referencia_externa,p.status)),v_busca)>0
    ORDER BY p.created_at DESC,p.id LIMIT 200
  ) x;
 WHEN 'matriculas' THEN
  SELECT jsonb_agg(to_jsonb(x)) INTO v_lista FROM (
   SELECT m.id,m.status,a.nome AS aluno,t.nome AS turma,p.id AS pagamento_id,
    CASE WHEN m.status NOT IN ('solicitada','suspensa') THEN 'Estado da matrícula incompatível'
     WHEN p.id IS NULL THEN 'Pagamento aprovado obrigatório'
     WHEN t.inicio_em IS NULL OR t.status NOT IN ('planejada','ativa') THEN 'Turma sem início oficial ou indisponível'
     WHEN EXISTS(SELECT 1 FROM public.periodos_acesso WHERE matricula_id=m.id)
       OR EXISTS(SELECT 1 FROM public.operacoes_grupo_whatsapp WHERE matricula_id=m.id AND acao='adicionar')
      THEN 'Já existe histórico de concessão'
     END AS impedimento
   FROM public.matriculas m JOIN public.alunos a ON a.id=m.aluno_id LEFT JOIN public.turmas t ON t.id=m.turma_id
    LEFT JOIN LATERAL (
     SELECT pg.id FROM public.pagamentos pg WHERE pg.matricula_id=m.id AND pg.aluno_id=m.aluno_id
      AND pg.status='aprovado' AND pg.execucao_integracao_id IS NULL ORDER BY pg.pago_em DESC NULLS LAST,pg.id LIMIT 1
    ) p ON true
    WHERE m.execucao_integracao_id IS NULL AND a.execucao_integracao_id IS NULL
     AND strpos(lower(concat_ws(' ',a.nome,t.nome,m.status)),v_busca)>0 ORDER BY m.created_at DESC,m.id LIMIT 200
  ) x;
 WHEN 'remocoes' THEN
  SELECT jsonb_agg(to_jsonb(x)) INTO v_lista FROM (
   SELECT o.id,o.status,a.nome AS aluno,g.nome AS grupo,o.created_at,au.justificativa
   FROM magika_private.auditoria_operacoes_administrativas au JOIN public.operacoes_grupo_whatsapp o ON o.id=au.alvo
    JOIN public.alunos a ON a.id=o.aluno_id JOIN public.grupos_whatsapp g ON g.id=o.grupo_id
   WHERE au.acao='solicitar_remocao' AND o.execucao_integracao_id IS NULL
    AND strpos(lower(concat_ws(' ',a.nome,g.nome,o.status)),v_busca)>0 ORDER BY o.created_at DESC,o.id LIMIT 200
  ) x;
 WHEN 'participacoes' THEN
  SELECT jsonb_agg(to_jsonb(x)) INTO v_lista FROM (
   SELECT DISTINCT a.id AS aluno_id,a.nome AS aluno,t.id AS turma_id,t.nome AS turma,g.id AS grupo_id,g.nome AS grupo
   FROM public.participacoes_grupo pa JOIN public.alunos a ON a.id=pa.aluno_id JOIN public.grupos_whatsapp g ON g.id=pa.grupo_id
    JOIN public.turmas_grupos_whatsapp tg ON tg.grupo_whatsapp_id=g.id AND tg.ativo
    JOIN public.turmas t ON t.id=tg.turma_id
    JOIN public.periodos_acesso p ON p.aluno_id=a.id AND p.grupo_id=g.id
    JOIN public.matriculas m ON m.id=p.matricula_id AND m.turma_id=t.id AND m.aluno_id=a.id
   WHERE pa.status='membro' AND p.status IN ('ativo','vencido') AND p.termina_em<=clock_timestamp()
    AND pa.execucao_integracao_id IS NULL AND a.execucao_integracao_id IS NULL AND g.execucao_integracao_id IS NULL
    AND tg.execucao_integracao_id IS NULL AND t.execucao_integracao_id IS NULL AND p.execucao_integracao_id IS NULL
    AND m.execucao_integracao_id IS NULL AND g.ativo AND g.autorizado AND g.disponivel_no_whatsapp
    AND g.modo_operacao='operacao_controlada'
    AND strpos(lower(concat_ws(' ',a.nome,t.nome,g.nome)),v_busca)>0
    AND NOT EXISTS(SELECT 1 FROM public.periodos_acesso vig WHERE vig.aluno_id=a.id AND vig.grupo_id=g.id
     AND vig.status IN ('ativo','agendado') AND vig.termina_em>clock_timestamp() AND vig.execucao_integracao_id IS NULL)
   ORDER BY aluno,turma,grupo,aluno_id,turma_id,grupo_id LIMIT 200
  ) x;
 ELSE RAISE EXCEPTION 'Módulo administrativo inválido' USING ERRCODE='22023';
 END CASE;
 RETURN coalesce(v_lista,'[]'::jsonb);
END $func$;

REVOKE ALL ON FUNCTION magika_private.autorizar_operacao_administrativa(boolean),
 magika_private.editar_aluno_administrativo(jsonb),magika_private.editar_turma_administrativa(jsonb),
 magika_private.registrar_pagamento_administrativo(jsonb),magika_private.validar_ativacao_administrativa(public.pagamentos),
 magika_private.solicitar_remocao_administrativa(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.crm_executar_operacao_administrativa(text,uuid,text),
 public.crm_listar_operacoes_administrativas(text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.crm_executar_operacao_administrativa(text,uuid,text),
 public.crm_listar_operacoes_administrativas(text,text) TO authenticated;

COMMIT;
