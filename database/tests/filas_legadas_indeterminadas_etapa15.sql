-- Exclusivamente clone descartavel da composicao H1. Sem chamadas externas.
BEGIN;
DO $guard$
BEGIN
 IF current_database() !~ '^magika_adaptador_[a-f0-9]{8}$' OR current_user <> 'postgres'
 OR session_user <> 'postgres' OR EXISTS (SELECT 1 FROM pg_constraint WHERE conname='integracao_bloqueada')
 THEN RAISE EXCEPTION 'Somente clone descartavel H1'; END IF;
END $guard$;
CREATE TEMP TABLE legado_ids(id uuid PRIMARY KEY, acao text NOT NULL, antes jsonb) ON COMMIT PRESERVE ROWS;
DO $teste$
DECLARE
 titular uuid:=gen_random_uuid();
 bot uuid:=gen_random_uuid();
 sessao uuid:=gen_random_uuid();
 inclusor uuid:=gen_random_uuid();
 removedor uuid:=gen_random_uuid();
 trabalhador uuid;
 aluno uuid;
 grupo uuid;
 op uuid;
 acao text;
 rpc text;
 resposta jsonb;
 i integer;
BEGIN
 INSERT INTO auth.users(id) VALUES(titular);
 -- O clone ja possui bot operacional do ensaio anterior. Preservar a unicidade.
 UPDATE public.bots SET habilitado_operacao=false WHERE habilitado_operacao=true;
 INSERT INTO public.bots(id,nome,telefone,ativo,habilitado_operacao)
 VALUES(bot,'Fixture legado indeterminado','+5581999900961',true,true);
 INSERT INTO public.configuracoes_bot(bot_id,limite_tentativas) VALUES(bot,3)
 ON CONFLICT(bot_id) DO UPDATE SET limite_tentativas=excluded.limite_tentativas;
 INSERT INTO public.sessoes_bot(id,bot_id,estado,conectado_em) VALUES(sessao,bot,'conectado',now());
 INSERT INTO magika_private.vinculos_workers_operacionais(worker_id,sessao_id,usuario_id,finalidade,valido_ate)
 VALUES(inclusor,sessao,titular,'inclusao',now()+interval '1 hour'),
 (removedor,sessao,titular,'remocao',now()+interval '1 hour');
 FOR i IN 1..4 LOOP
  acao:=CASE WHEN i=4 THEN 'remover' ELSE 'adicionar' END;
  trabalhador:=CASE WHEN i=4 THEN removedor ELSE inclusor END;
  INSERT INTO public.alunos(nome,telefone) VALUES('Fixture legado '||i,'+558199990096'||(i+1)) RETURNING id INTO aluno;
  INSERT INTO public.grupos_whatsapp(nome,whatsapp_group_id,ativo,autorizado,disponivel_no_whatsapp,modo_operacao)
  VALUES('Fixture legado '||i,'12036379090000900'||i||'@g.us',true,true,true,'operacao_controlada') RETURNING id INTO grupo;
  INSERT INTO public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,status,tentativas,agendada_para,resultado)
  VALUES(aluno,grupo,acao,'indeterminada',2,now()-interval '1 day',jsonb_build_object('fixture','legado','ordem',i))
  RETURNING id INTO op;
  INSERT INTO legado_ids SELECT o.id,o.acao,to_jsonb(o) FROM public.operacoes_grupo_whatsapp o WHERE o.id=op;
  rpc:=CASE WHEN i=4 THEN 'reivindicar_remocao_especifica_grupo_whatsapp' ELSE 'reivindicar_inclusao_especifica_grupo_whatsapp' END;
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',titular)::text,true);
  SET LOCAL ROLE authenticated;
  resposta:=public.executar_rpc_worker_operacional(rpc,jsonb_build_object('p_operacao_id',op,'p_lease_segundos',240),trabalhador);
  IF resposta IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'Legado indeterminado reivindicado'; END IF;
  BEGIN
   PERFORM public.executar_rpc_worker_operacional(
    CASE WHEN i=4 THEN 'reconciliar_remocao_grupo_whatsapp' ELSE 'confirmar_inclusao_grupo_whatsapp' END,
    jsonb_build_object('p_operacao_id',op,'p_lease_token',gen_random_uuid(),'p_membro_encontrado',false),trabalhador);
   RAISE EXCEPTION 'Legado sem titularidade aceitou finalizacao ou reconciliacao';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  RESET ROLE;
 END LOOP;
 IF EXISTS(SELECT 1 FROM legado_ids l JOIN public.operacoes_grupo_whatsapp o ON o.id=l.id WHERE to_jsonb(o) IS DISTINCT FROM l.antes)
 OR EXISTS(SELECT 1 FROM legado_ids l JOIN magika_private.titulares_operacionais t ON t.operacao_id=l.id)
 THEN RAISE EXCEPTION 'Tentativas recusadas alteraram historico ou titularidade'; END IF;
END $teste$;
COMMIT;
DO $persistencia$
BEGIN
 IF (SELECT count(*) FROM legado_ids l JOIN public.operacoes_grupo_whatsapp o ON o.id=l.id WHERE to_jsonb(o)=l.antes)<>4
 OR EXISTS(SELECT 1 FROM legado_ids l JOIN magika_private.titulares_operacionais t ON t.operacao_id=l.id)
 THEN RAISE EXCEPTION 'Historico legado divergente apos COMMIT'; END IF;
END $persistencia$;
DROP TABLE legado_ids;
