-- Teste funcional das RPCs estaticas ja aplicadas; sem redefinir funcoes.
BEGIN;
DO $$ BEGIN IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' THEN RAISE EXCEPTION 'Banco descartavel obrigatorio'; END IF; END $$;
DO $$
DECLARE bot uuid:=gen_random_uuid(); outro uuid:=gen_random_uuid();
 grupo constant uuid:='a9000000-0000-4000-8000-000000000003';
 aluno uuid; periodo uuid; operacao uuid; trabalhador uuid:=gen_random_uuid();
 ac text; n integer; teto integer; obtido integer; estado text; seq integer:=0;
 usuario uuid:=gen_random_uuid(); sessao uuid:=gen_random_uuid(); wi uuid:=gen_random_uuid(); wr uuid:=gen_random_uuid(); chamada text; snapshot jsonb;
BEGIN
 -- Isolar a configuracao da fixture sem alterar dados fora da transacao.
 UPDATE public.bots SET habilitado_operacao=false WHERE habilitado_operacao;
 IF magika_private.limite_tentativas_bot_unico() IS NOT NULL THEN RAISE EXCEPTION 'Sem bot deveria bloquear'; END IF;
 INSERT INTO public.bots(id,nome,telefone,ativo,habilitado_operacao) VALUES(bot,'Fixture limite','+5581999900901',true,true);
 INSERT INTO public.configuracoes_bot(bot_id,limite_tentativas) VALUES(bot,3) ON CONFLICT(bot_id) DO UPDATE SET limite_tentativas=excluded.limite_tentativas;
 IF magika_private.limite_tentativas_bot_unico() IS DISTINCT FROM 3 THEN RAISE EXCEPTION 'Limite nao resolvido'; END IF;
 -- A restricao V1 impede dois bots operacionais. Preservar e testar a restricao.
 BEGIN
  INSERT INTO public.bots(id,nome,telefone,ativo,habilitado_operacao) VALUES(outro,'Fixture ambigua','+5581999900902',true,true);
  RAISE EXCEPTION 'Segundo bot operacional indevidamente permitido';
 EXCEPTION WHEN unique_violation THEN
  IF SQLERRM NOT LIKE '%magika_v1_um_bot_operacional%' THEN RAISE; END IF;
 END;
 INSERT INTO public.bots(id,nome,telefone,ativo,habilitado_operacao) VALUES(outro,'Fixture inativa','+5581999900902',true,false);
 INSERT INTO public.configuracoes_bot(bot_id,limite_tentativas) VALUES(outro,4) ON CONFLICT(bot_id) DO UPDATE SET limite_tentativas=excluded.limite_tentativas;
 IF magika_private.limite_tentativas_bot_unico() IS DISTINCT FROM 3 THEN RAISE EXCEPTION 'Bot desabilitado alterou limite'; END IF;


 INSERT INTO auth.users(id,email) VALUES(usuario,'fixture-reivindicacao@example.invalid');
 INSERT INTO public.sessoes_bot(id,bot_id,estado,conectado_em) VALUES(sessao,bot,'conectado',now());
 INSERT INTO magika_private.vinculos_workers_operacionais(worker_id,sessao_id,usuario_id,finalidade,valido_ate) VALUES(wi,sessao,usuario,'inclusao',now()+interval '1 hour'),(wr,sessao,usuario,'remocao',now()+interval '1 hour');
 -- Negativas devem preceder qualquer leitura da operacao ou recuperacao de lease.
 SELECT jsonb_agg(to_jsonb(o) ORDER BY id) INTO snapshot FROM public.operacoes_grupo_whatsapp o;
 FOREACH chamada IN ARRAY ARRAY[
 'public.reivindicar_inclusao_especifica_grupo_whatsapp($1,$2,180)',
 'public.reivindicar_remocao_especifica_grupo_whatsapp($1,$2,180)',
 'public.reivindicar_operacoes_grupo_whatsapp($1,50,180)',
 'public.reivindicar_remocoes_grupo_whatsapp($1,50,180)'] LOOP
  PERFORM set_config('request.jwt.claims','{}',true);
  BEGIN EXECUTE 'SELECT count(*) FROM '||chamada USING wi,outro; RAISE EXCEPTION 'Chamada sem identidade aceita'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',usuario,'role','service_role')::text,true);
  BEGIN EXECUTE 'SELECT count(*) FROM '||chamada USING outro,outro; RAISE EXCEPTION 'Worker desconhecido aceito'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 END LOOP;
 IF (SELECT jsonb_agg(to_jsonb(o) ORDER BY id) FROM public.operacoes_grupo_whatsapp o) IS DISTINCT FROM snapshot THEN RAISE EXCEPTION 'Negativas alteraram fila'; END IF;
 FOREACH teto IN ARRAY ARRAY[1,3,10] LOOP
 UPDATE public.configuracoes_bot SET limite_tentativas=teto WHERE bot_id=bot;
 IF magika_private.limite_tentativas_bot_unico() IS DISTINCT FROM teto THEN RAISE EXCEPTION 'Limite atualizado nao resolvido'; END IF;
 FOREACH ac IN ARRAY ARRAY['adicionar','remover'] LOOP
  trabalhador:=CASE WHEN ac='adicionar' THEN wi ELSE wr END;
  FOR n IN (teto-1)..(teto+1) LOOP
   seq:=seq+1;
   aluno:=gen_random_uuid(); periodo:=NULL; operacao:=gen_random_uuid();
   INSERT INTO public.alunos(id,nome,telefone) VALUES(aluno,'Fixture fronteira','+558199991'||lpad(seq::text,4,'0'));
   IF ac='adicionar' THEN
    INSERT INTO public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status)
      VALUES(aluno,grupo,now()-interval '1 day',now()+interval '2 days','ativo') RETURNING id INTO periodo;
   END IF;
   INSERT INTO public.participacoes_grupo(aluno_id,grupo_id,status)
    VALUES(aluno,grupo,CASE WHEN ac='adicionar' THEN 'removido' ELSE 'remocao_pendente' END);
   INSERT INTO public.operacoes_grupo_whatsapp(id,aluno_id,grupo_id,acao,status,tipo_concessao,periodo_origem_id,tentativas,agendada_para)
    VALUES(operacao,aluno,grupo,ac,'falha',CASE WHEN ac='adicionar' THEN 'reinsercao' ELSE 'primeira_concessao' END,periodo,n,now()-interval '1 day');
   -- Executar sob papel real da API, nao como proprietario.
   SET LOCAL ROLE service_role;
   IF ac='adicionar' THEN
    SELECT count(*) INTO obtido FROM public.reivindicar_inclusao_especifica_grupo_whatsapp(trabalhador,operacao,180);
   ELSE
    SELECT count(*) INTO obtido FROM public.reivindicar_remocao_especifica_grupo_whatsapp(trabalhador,operacao,180);
   END IF;
   RESET ROLE;
   IF obtido<>(CASE WHEN n=teto-1 THEN 1 ELSE 0 END) THEN RAISE EXCEPTION 'Fronteira especifica %, %',ac,n; END IF;
   SELECT tentativas,status INTO obtido,estado FROM public.operacoes_grupo_whatsapp WHERE id=operacao;
   IF obtido<>(CASE WHEN n=teto-1 THEN teto ELSE n END) OR estado<>(CASE WHEN n=teto-1 THEN 'processando' ELSE 'falha' END) THEN RAISE EXCEPTION 'Estado de fronteira %, %',ac,n; END IF;
   IF n>=teto THEN
    SET LOCAL ROLE service_role;
    IF ac='adicionar' THEN
     IF EXISTS(SELECT 1 FROM public.reivindicar_operacoes_grupo_whatsapp(trabalhador,50,180) r WHERE r.operacao_id=operacao) THEN RAISE EXCEPTION 'Inclusao esgotada em lote'; END IF;
    ELSE
     IF EXISTS(SELECT 1 FROM public.reivindicar_remocoes_grupo_whatsapp(trabalhador,50,180) r WHERE r.operacao_id=operacao) THEN RAISE EXCEPTION 'Remocao esgotada em lote'; END IF;
    END IF;
    RESET ROLE;
    IF NOT EXISTS(SELECT 1 FROM public.operacoes_grupo_whatsapp WHERE id=operacao AND tentativas=n AND status='falha' AND worker_id IS NULL AND lease_token IS NULL) THEN RAISE EXCEPTION 'Fila esgotada alterada'; END IF;
   END IF;
  END LOOP;
 END LOOP;
 END LOOP;
 RAISE NOTICE 'OK composicao identidade e limites: oito negativas diretas, 18 fronteiras especificas e 12 negativas em lote; sem efeitos externos';
END $$;
ROLLBACK;
