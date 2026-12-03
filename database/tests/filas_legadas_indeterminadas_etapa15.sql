-- Exclusivamente clone descartavel da composicao H1. Sem chamadas externas.
BEGIN;
DO $guard$
BEGIN
 IF current_database() !~ '^magika_adaptador_[a-f0-9]{8}$' OR current_user <> 'postgres'
 OR session_user <> 'postgres' OR EXISTS (SELECT 1 FROM pg_constraint WHERE conname='integracao_bloqueada')
 THEN RAISE EXCEPTION 'Somente clone descartavel H1'; END IF;
END $guard$;
CREATE TEMP TABLE legado_ids(id uuid PRIMARY KEY, acao text NOT NULL, antes jsonb, fila text NOT NULL DEFAULT 'participacao') ON COMMIT PRESERVE ROWS;
DO $teste$
DECLARE
 titular uuid:=gen_random_uuid();
 bot uuid:=gen_random_uuid();
 sessao uuid:=gen_random_uuid();
 inclusor uuid:=gen_random_uuid();
 removedor uuid:=gen_random_uuid();
 notificador uuid:=gen_random_uuid();
 curso uuid; turma uuid; produto uuid; matricula uuid; pagamento uuid; periodo uuid;
 esperado boolean; lease uuid; ids_notificacoes uuid[]; id_interno uuid; id_obsoleta uuid; periodo_vencido uuid; aluno_vencido uuid; grupo_vencido uuid;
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
 (removedor,sessao,titular,'remocao',now()+interval '1 hour'),(notificador,sessao,titular,'notificacao',now()+interval '1 hour');
 INSERT INTO public.cursos(nome,formato) VALUES('Fixture fila legada','turma') RETURNING id INTO curso;
 FOR i IN 1..18 LOOP
  acao:=CASE WHEN i IN (4,5,6,16,17,18) THEN 'remover' ELSE 'adicionar' END;
  trabalhador:=CASE WHEN acao='remover' THEN removedor ELSE inclusor END;
  INSERT INTO public.turmas(curso_id,nome,status,inicio_em,data_inicio)
  VALUES(curso,'Turma legada '||i,'ativa',now()-interval '1 day',current_date-1) RETURNING id INTO turma;
  INSERT INTO public.alunos(nome,telefone) VALUES('Fixture legado '||i,'+558199996'||lpad(i::text,4,'0')) RETURNING id INTO aluno;
  INSERT INTO public.grupos_whatsapp(nome,whatsapp_group_id,ativo,autorizado,disponivel_no_whatsapp,modo_operacao)
  VALUES('Fixture legado '||i,'120363790900009'||lpad(i::text,2,'0')||'@g.us',true,i<>12,i<>13,'operacao_controlada') RETURNING id INTO grupo;
  pagamento:=NULL; matricula:=NULL; periodo:=NULL;
  IF acao='adicionar' THEN
   INSERT INTO public.produtos(curso_id,turma_id,nome,tipo,duracao_dias)
    VALUES(curso,turma,'Produto legado','matricula_turma',30) RETURNING id INTO produto;
   INSERT INTO public.matriculas(aluno_id,curso_id,turma_id,produto_id,status)
    VALUES(aluno,curso,turma,produto,'solicitada') RETURNING id INTO matricula;
   -- Sem vinculo turma/grupo ate depois do pagamento, para nao gerar outra operacao.
   INSERT INTO public.pagamentos(aluno_id,matricula_id,produto_id,valor,status)
    VALUES(aluno,matricula,produto,1,CASE WHEN i=14 THEN 'pendente' ELSE 'aprovado' END) RETURNING id INTO pagamento;
  ELSE
   INSERT INTO public.participacoes_grupo(aluno_id,grupo_id,status) VALUES(aluno,grupo,'remocao_pendente');
  END IF;
  INSERT INTO public.turmas_grupos_whatsapp(turma_id,grupo_whatsapp_id,ativo) VALUES(turma,grupo,true);
  IF i IN (15,17) THEN
   INSERT INTO public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status)
    VALUES(aluno,grupo,now()-interval '2 days',now()+CASE WHEN i=17 THEN interval '1 day' ELSE interval '-1 day' END,
      CASE WHEN i=17 THEN 'ativo' ELSE 'vencido' END) RETURNING id INTO periodo;
  END IF;
  IF i=15 THEN periodo_vencido:=periodo; aluno_vencido:=aluno; grupo_vencido:=grupo; END IF;
  INSERT INTO public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,status,tentativas,agendada_para,resultado,
    pagamento_id,matricula_id,tipo_concessao,periodo_origem_id)
  VALUES(aluno,grupo,acao,CASE WHEN i<=4 THEN 'indeterminada' WHEN i<=9 THEN 'concluida' WHEN i=10 THEN 'falha' ELSE 'pendente' END,
    CASE WHEN i<=10 THEN 2 ELSE 0 END,now()-interval '1 day',jsonb_build_object('fixture','legado','ordem',i),
    CASE WHEN i<>15 THEN pagamento END,CASE WHEN i<>15 THEN matricula END,
    CASE WHEN i=15 THEN 'reinsercao' ELSE 'primeira_concessao' END,CASE WHEN i=15 THEN periodo END)
  RETURNING id INTO op;
  INSERT INTO legado_ids(id,acao,antes) SELECT o.id,o.acao,to_jsonb(o) FROM public.operacoes_grupo_whatsapp o WHERE o.id=op;
  IF i BETWEEN 5 AND 10 THEN CONTINUE; END IF;
  IF i=18 THEN
   -- Registrar a fila concorrente sem acionar o produtor de pagamento aprovado.
   INSERT INTO public.produtos(curso_id,turma_id,nome,tipo,duracao_dias)
     VALUES(curso,turma,'Concessao concorrente','matricula_turma',30) RETURNING id INTO produto;
   INSERT INTO public.matriculas(aluno_id,curso_id,turma_id,produto_id,status)
     VALUES(aluno,curso,turma,produto,'solicitada') RETURNING id INTO matricula;
   INSERT INTO public.pagamentos(aluno_id,matricula_id,produto_id,valor,status)
     VALUES(aluno,matricula,produto,1,'pendente') RETURNING id INTO pagamento;
   INSERT INTO public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,status,pagamento_id,matricula_id)
     VALUES(aluno,grupo,'adicionar','pendente',pagamento,matricula);
  END IF;
  rpc:=CASE WHEN acao='remover' THEN 'reivindicar_remocao_especifica_grupo_whatsapp' ELSE 'reivindicar_inclusao_especifica_grupo_whatsapp' END;
  esperado:=i IN (11,16);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',titular)::text,true);
  BEGIN
   SET LOCAL ROLE authenticated;
   resposta:=public.executar_rpc_worker_operacional(rpc,jsonb_build_object('p_operacao_id',op,'p_lease_segundos',240),trabalhador);
   IF jsonb_array_length(resposta)<>(CASE WHEN esperado THEN 1 ELSE 0 END) THEN
    RAISE EXCEPTION 'Elegibilidade inesperada no caso %: %',i,jsonb_array_length(resposta);
   END IF;
   IF esperado THEN
    lease:=(resposta->0->>'lease_token')::uuid;
    IF lease IS NULL THEN RAISE EXCEPTION 'Caso elegivel sem lease'; END IF;
    IF public.consultar_operacao_participacao_worker(op,trabalhador,gen_random_uuid(),
       CASE WHEN acao='adicionar' THEN 'inclusao' ELSE 'remocao' END) IS NOT NULL
    THEN RAISE EXCEPTION 'Lease incorreto retornou dados'; END IF;
    IF public.executar_rpc_worker_operacional(rpc,jsonb_build_object('p_operacao_id',op,'p_lease_segundos',240),trabalhador)
      IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'Repeticao da reserva duplicou lease'; END IF;
   ELSIF i<=4 THEN
    BEGIN
     PERFORM public.executar_rpc_worker_operacional(
      CASE WHEN acao='remover' THEN 'reconciliar_remocao_grupo_whatsapp' ELSE 'confirmar_inclusao_grupo_whatsapp' END,
      jsonb_build_object('p_operacao_id',op,'p_lease_token',gen_random_uuid(),'p_membro_encontrado',false),trabalhador);
     RAISE EXCEPTION 'Legado sem titularidade aceitou finalizacao ou reconciliacao';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
   END IF;
   RAISE EXCEPTION USING ERRCODE='P9015', MESSAGE='Reverter ensaio de reivindicacao';
  EXCEPTION WHEN SQLSTATE 'P9015' THEN NULL;
  END;
 END LOOP;
 FOR i IN 1..9 LOOP
  INSERT INTO public.notificacoes(aluno_id,grupo_id,periodo_acesso_id,canal,tipo,status,tentativas,agendada_para,chave_evento,mensagem)
  VALUES(CASE WHEN i=1 THEN aluno_vencido ELSE aluno END,CASE WHEN i=1 THEN grupo_vencido ELSE grupo END,
    CASE WHEN i=1 THEN periodo_vencido END,CASE WHEN i=5 THEN 'interno' ELSE 'whatsapp' END,
    CASE WHEN i=1 THEN 'acesso_proximo_vencimento' WHEN i<=4 THEN 'acesso_vencido' ELSE 'remocao_pendente' END,
    'pendente',0,now()-interval '1 year','fixture-legado-'||i,'Fixture sem efeito externo') RETURNING id INTO op;
  INSERT INTO legado_ids SELECT o.id,'notificar',to_jsonb(o),'notificacao' FROM public.notificacoes o WHERE o.id=op;
  IF i=5 THEN id_interno:=op; END IF;
  IF i=1 THEN id_obsoleta:=op; END IF;
 END LOOP;
 BEGIN
  SET LOCAL ROLE authenticated;
  BEGIN
   PERFORM public.reivindicar_notificacoes(100,inclusor,240);
   RAISE EXCEPTION 'Inclusor reivindicou notificacao';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  SELECT array_agg(n.notificacao_id) INTO ids_notificacoes FROM public.reivindicar_notificacoes(100,notificador,240) n;
  RESET ROLE;
  IF (SELECT count(*) FROM legado_ids WHERE fila='notificacao' AND id=ANY(ids_notificacoes))<>4
     OR id_interno=ANY(ids_notificacoes) OR NOT (id_obsoleta=ANY(ids_notificacoes))
     OR EXISTS (SELECT 1 FROM legado_ids WHERE fila='notificacao' AND antes->>'tipo'='remocao_pendente'
                AND id=ANY(ids_notificacoes))
  THEN RAISE EXCEPTION 'Contrato de selecao da fila legada divergiu'; END IF;
  SELECT n.lease_token INTO STRICT lease FROM public.notificacoes n WHERE n.id=id_obsoleta;
  SET LOCAL ROLE authenticated;
  IF public.iniciar_envio_notificacao(id_obsoleta,notificador,gen_random_uuid()) IS DISTINCT FROM false
  THEN RAISE EXCEPTION 'Lease incorreto iniciou notificacao'; END IF;
  RESET ROLE;
  UPDATE public.notificacoes SET lease_expires_at=now()-interval '1 second' WHERE id=id_obsoleta;
  SET LOCAL ROLE authenticated;
  IF public.iniciar_envio_notificacao(id_obsoleta,notificador,lease) IS DISTINCT FROM false
  THEN RAISE EXCEPTION 'Lease vencido iniciou notificacao'; END IF;
  RESET ROLE;
  -- O worker H1 exclui remocao_pendente e canal interno, mas seleciona o aviso obsoleto.
  RAISE EXCEPTION USING ERRCODE='P9015',MESSAGE='Reverter reivindicacao das notificacoes';
 EXCEPTION WHEN SQLSTATE 'P9015' THEN NULL;
 END;
 IF EXISTS(SELECT 1 FROM legado_ids l JOIN public.operacoes_grupo_whatsapp o ON o.id=l.id WHERE to_jsonb(o) IS DISTINCT FROM l.antes)
 OR EXISTS(SELECT 1 FROM legado_ids l JOIN magika_private.titulares_operacionais t ON t.operacao_id=l.id)
 THEN RAISE EXCEPTION 'Tentativas recusadas alteraram historico ou titularidade'; END IF;
END $teste$;
COMMIT;
DO $persistencia$
BEGIN
 IF (SELECT count(*) FROM legado_ids l JOIN public.operacoes_grupo_whatsapp o ON o.id=l.id WHERE to_jsonb(o)=l.antes)<>18
 OR EXISTS(SELECT 1 FROM legado_ids l JOIN magika_private.titulares_operacionais t ON t.operacao_id=l.id)
 OR (SELECT count(*) FROM legado_ids l JOIN public.notificacoes o ON o.id=l.id WHERE to_jsonb(o)=l.antes)<>9
 OR (SELECT count(*) FROM legado_ids l JOIN public.operacoes_grupo_whatsapp o ON o.id=l.id WHERE o.status='pendente')<>8
 OR (SELECT count(*) FROM legado_ids l JOIN public.operacoes_grupo_whatsapp o ON o.id=l.id WHERE o.status='concluida')<>5
 OR (SELECT count(*) FROM legado_ids l JOIN public.operacoes_grupo_whatsapp o ON o.id=l.id WHERE o.status='falha')<>1
 OR (SELECT count(*) FROM legado_ids l JOIN public.operacoes_grupo_whatsapp o ON o.id=l.id WHERE o.status='indeterminada')<>4
 THEN RAISE EXCEPTION 'Historico legado divergente apos COMMIT'; END IF;
END $persistencia$;
DROP TABLE legado_ids;
