-- Proposta experimental exclusivamente para laboratorio. Nao e migration de producao.
-- Um unico bot operacional configurado; nao presume associacao multi-bot.
BEGIN;
DO $$ BEGIN
 IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' THEN
   RAISE EXCEPTION 'Banco descartavel obrigatorio';
 END IF;
END $$;

CREATE FUNCTION magika_private.limite_tentativas_bot_unico_ensaio()
RETURNS integer LANGUAGE plpgsql VOLATILE SET search_path='' AS $$
DECLARE limite integer; quantidade integer:=0; item record;
BEGIN
 FOR item IN
   SELECT c.limite_tentativas
   FROM public.bots b LEFT JOIN public.configuracoes_bot c ON c.bot_id=b.id
   WHERE b.ativo AND b.habilitado_operacao
   FOR SHARE OF b
 LOOP
   quantidade:=quantidade+1;
   limite:=item.limite_tentativas;
 END LOOP;
 IF quantidade<>1 OR limite IS NULL THEN RETURN NULL; END IF;
 -- Bloquear a configuracao selecionada enquanto a reivindicacao decide.
 SELECT c.limite_tentativas INTO limite
 FROM public.configuracoes_bot c JOIN public.bots b ON b.id=c.bot_id
 WHERE b.ativo AND b.habilitado_operacao
 FOR SHARE OF c;
 RETURN limite;
END $$;
REVOKE ALL ON FUNCTION magika_private.limite_tentativas_bot_unico_ensaio() FROM PUBLIC,anon,authenticated,service_role;

-- Injecao controlada em quatro definicoes existentes, apenas neste ensaio.
-- Exige ancora unica e preserva assinatura, ACL e restante do corpo.
DO $$
DECLARE assinatura text; definicao text; ancora text;
BEGIN
 FOREACH assinatura IN ARRAY ARRAY[
 'public.reivindicar_inclusao_especifica_grupo_whatsapp(uuid,uuid,integer)',
 'public.reivindicar_remocao_especifica_grupo_whatsapp(uuid,uuid,integer)',
 'public.reivindicar_operacoes_grupo_whatsapp(uuid,integer,integer)',
 'public.reivindicar_remocoes_grupo_whatsapp(uuid,integer,integer)']
 LOOP
   SELECT pg_get_functiondef(assinatura::regprocedure) INTO STRICT definicao;
   -- A inclusao especifica tambem consulta renovacoes antes de selecionar o candidato.
   -- Restringir a substituicao a predicados em linhas proprias da CTE de reivindicacao.
   ancora := E'\n      and o.agendada_para <= pg_catalog.now()';
   IF (length(definicao)-length(replace(definicao,ancora,'')))/length(ancora)<>1 THEN
     RAISE EXCEPTION 'Ancora nao unica: %',assinatura;
   END IF;
   EXECUTE replace(definicao,ancora,ancora||
     ' and o.tentativas < magika_private.limite_tentativas_bot_unico_ensaio()');
 END LOOP;
END $$;

DO $$
DECLARE bot uuid:=gen_random_uuid(); outro uuid:=gen_random_uuid();
 grupo constant uuid:='a9000000-0000-4000-8000-000000000003';
 aluno uuid; periodo uuid; operacao uuid; trabalhador uuid:=gen_random_uuid();
 ac text; n integer; obtido integer; estado text;
BEGIN
 -- Isolar a configuracao da fixture sem alterar dados fora da transacao.
 UPDATE public.bots SET habilitado_operacao=false WHERE habilitado_operacao;
 IF magika_private.limite_tentativas_bot_unico_ensaio() IS NOT NULL THEN RAISE EXCEPTION 'Sem bot deveria bloquear'; END IF;
 INSERT INTO public.bots(id,nome,telefone,ativo,habilitado_operacao) VALUES(bot,'Fixture limite','+5581999900901',true,true);
 INSERT INTO public.configuracoes_bot(bot_id,limite_tentativas) VALUES(bot,3) ON CONFLICT(bot_id) DO UPDATE SET limite_tentativas=excluded.limite_tentativas;
 IF magika_private.limite_tentativas_bot_unico_ensaio() IS DISTINCT FROM 3 THEN RAISE EXCEPTION 'Limite nao resolvido'; END IF;
 -- A restricao V1 impede dois bots operacionais. Preservar e testar a restricao.
 BEGIN
  INSERT INTO public.bots(id,nome,telefone,ativo,habilitado_operacao) VALUES(outro,'Fixture ambigua','+5581999900902',true,true);
  RAISE EXCEPTION 'Segundo bot operacional indevidamente permitido';
 EXCEPTION WHEN unique_violation THEN
  IF SQLERRM NOT LIKE '%magika_v1_um_bot_operacional%' THEN RAISE; END IF;
 END;
 INSERT INTO public.bots(id,nome,telefone,ativo,habilitado_operacao) VALUES(outro,'Fixture inativa','+5581999900902',true,false);
 INSERT INTO public.configuracoes_bot(bot_id,limite_tentativas) VALUES(outro,4) ON CONFLICT(bot_id) DO UPDATE SET limite_tentativas=excluded.limite_tentativas;
 IF magika_private.limite_tentativas_bot_unico_ensaio() IS DISTINCT FROM 3 THEN RAISE EXCEPTION 'Bot desabilitado alterou limite'; END IF;

 FOREACH ac IN ARRAY ARRAY['adicionar','remover'] LOOP
  FOR n IN 2..4 LOOP
   aluno:=gen_random_uuid(); periodo:=NULL; operacao:=gen_random_uuid();
   INSERT INTO public.alunos(id,nome,telefone) VALUES(aluno,'Fixture fronteira','+55819999009'||CASE WHEN ac='adicionar' THEN '1' ELSE '2' END||n::text);
   IF ac='adicionar' THEN
    INSERT INTO public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status)
      VALUES(aluno,grupo,now()-interval '1 day',now()+interval '2 days','ativo') RETURNING id INTO periodo;
   END IF;
   INSERT INTO public.participacoes_grupo(aluno_id,grupo_id,status)
    VALUES(aluno,grupo,CASE WHEN ac='adicionar' THEN 'removido' ELSE 'remocao_pendente' END);
   INSERT INTO public.operacoes_grupo_whatsapp(id,aluno_id,grupo_id,acao,status,tipo_concessao,periodo_origem_id,tentativas,agendada_para)
    VALUES(operacao,aluno,grupo,ac,'falha',CASE WHEN ac='adicionar' THEN 'reinsercao' ELSE 'primeira_concessao' END,periodo,n,now()-interval '1 day');
   IF ac='adicionar' THEN
    SELECT count(*) INTO obtido FROM public.reivindicar_inclusao_especifica_grupo_whatsapp(trabalhador,operacao,180);
   ELSE
    SELECT count(*) INTO obtido FROM public.reivindicar_remocao_especifica_grupo_whatsapp(trabalhador,operacao,180);
   END IF;
   IF obtido<>(CASE WHEN n=2 THEN 1 ELSE 0 END) THEN RAISE EXCEPTION 'Fronteira especifica %, %',ac,n; END IF;
   SELECT tentativas,status INTO obtido,estado FROM public.operacoes_grupo_whatsapp WHERE id=operacao;
   IF obtido<>(CASE WHEN n=2 THEN 3 ELSE n END) OR estado<>(CASE WHEN n=2 THEN 'processando' ELSE 'falha' END) THEN RAISE EXCEPTION 'Estado de fronteira %, %',ac,n; END IF;
   IF n>=3 THEN
    IF ac='adicionar' THEN
     IF EXISTS(SELECT 1 FROM public.reivindicar_operacoes_grupo_whatsapp(trabalhador,50,180) r WHERE r.operacao_id=operacao) THEN RAISE EXCEPTION 'Inclusao esgotada em lote'; END IF;
    ELSE
     IF EXISTS(SELECT 1 FROM public.reivindicar_remocoes_grupo_whatsapp(trabalhador,50,180) r WHERE r.operacao_id=operacao) THEN RAISE EXCEPTION 'Remocao esgotada em lote'; END IF;
    END IF;
    IF NOT EXISTS(SELECT 1 FROM public.operacoes_grupo_whatsapp WHERE id=operacao AND tentativas=n AND status='falha' AND worker_id IS NULL AND lease_token IS NULL) THEN RAISE EXCEPTION 'Fila esgotada alterada'; END IF;
   END IF;
  END LOOP;
 END LOOP;
 RAISE NOTICE 'OK limite bot unico: ausencia, unicidade V1, bot desabilitado, seis fronteiras especificas e quatro negativas em lote; sem efeitos externos';
END $$;
ROLLBACK;
