-- Fixture exclusivamente descartavel; IDs e cenarios sinteticos.
BEGIN;
DO $guard$ BEGIN
 IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}(_integral)?$' OR current_user <> 'postgres' THEN
  RAISE EXCEPTION 'Somente laboratorio descartavel';
 END IF;
END $guard$;
CREATE TEMP TABLE fixture_recuperacao(n int, aluno uuid, turma uuid, matricula uuid, pagamento uuid, grupo uuid, periodo uuid, operacao uuid, criacao uuid, chave uuid, worker uuid, token uuid, estado text, chamada boolean, lease text) ON COMMIT DROP;
INSERT INTO fixture_recuperacao
SELECT n, md5('rec-aluno-'||n)::uuid, md5('rec-turma-'||n)::uuid, md5('rec-matricula-'||n)::uuid,
 md5('rec-pagamento-'||n)::uuid,md5('rec-grupo-'||n)::uuid,md5('rec-periodo-'||n)::uuid,
 md5('rec-operacao-'||n)::uuid,md5('rec-criacao-'||n)::uuid,md5('rec-chave-'||n)::uuid,
 md5('rec-worker-'||n)::uuid,md5('rec-token-'||n)::uuid,estado,chamada,lease
FROM (VALUES (1,'pendente',false,NULL),(2,'processando',false,'valid'),(3,'processando',false,'expired'),
 (4,'processando',true,'expired'),(5,'indeterminada',true,NULL),(6,'falha',false,NULL),
 (7,'falha',false,NULL),(8,'concluida',true,NULL),(9,'cancelada',false,NULL),
 (10,'indeterminada',true,NULL),(11,'pendente',false,NULL),(12,'processando',true,'valid')) v(n,estado,chamada,lease);
INSERT INTO public.cursos(id,nome,formato) VALUES(md5('rec-curso')::uuid,'Curso sintetico recuperacao','turma');
INSERT INTO public.alunos(id,nome) SELECT aluno,'Aluno sintetico recuperacao '||n FROM fixture_recuperacao;
INSERT INTO public.turmas(id,curso_id,nome,data_inicio,hora_inicio,inicio_em,status)
 SELECT turma,md5('rec-curso')::uuid,'Turma sintetica '||n,'2026-11-01','20:00','2026-11-01 23:00+00','ativa' FROM fixture_recuperacao;
INSERT INTO public.matriculas(id,aluno_id,curso_id,turma_id)
 SELECT matricula,aluno,md5('rec-curso')::uuid,turma FROM fixture_recuperacao;
INSERT INTO public.pagamentos(id,aluno_id,matricula_id,valor,status)
 SELECT pagamento,aluno,matricula,10,'pendente' FROM fixture_recuperacao;
INSERT INTO public.grupos_whatsapp(id,turma_id,nome)
 SELECT grupo,turma,'Grupo sintetico '||n FROM fixture_recuperacao;
INSERT INTO public.periodos_acesso(id,aluno_id,matricula_id,grupo_id,pagamento_id,inicio_em,termina_em)
 SELECT periodo,aluno,matricula,grupo,pagamento,'2026-11-01 23:00+00','2027-11-01 23:00+00' FROM fixture_recuperacao;
INSERT INTO public.operacoes_grupo_whatsapp(id,aluno_id,grupo_id,pagamento_id,matricula_id,acao,tipo_concessao,periodo_origem_id,chave_idempotencia,status,tentativas,worker_id,lease_token,lease_expires_at,chamada_externa_iniciada_em,resultado,ultimo_erro,concluido_em)
 SELECT operacao,aluno,grupo,CASE WHEN n<=8 THEN pagamento END,CASE WHEN n<=8 THEN matricula END,
 CASE WHEN n BETWEEN 9 AND 10 THEN 'remover' ELSE 'adicionar' END,
 CASE WHEN n>=11 THEN 'reinsercao' ELSE 'primeira_concessao' END,CASE WHEN n>=11 THEN periodo END,chave,estado,
 CASE WHEN n=7 THEN 99 WHEN n=1 OR n=11 THEN 0 ELSE 1 END,
 CASE WHEN lease IS NOT NULL THEN worker END,CASE WHEN lease IS NOT NULL THEN token END,
 CASE lease WHEN 'valid' THEN '2099-01-01'::timestamptz WHEN 'expired' THEN '2020-01-01'::timestamptz END,
 CASE WHEN chamada THEN '2026-11-02 00:00+00'::timestamptz END,
 jsonb_build_object('fixture',n,'externa_iniciada',chamada),CASE WHEN estado='falha' THEN 'falha sintetica' END,
 CASE WHEN estado='concluida' THEN '2026-11-02 00:01+00'::timestamptz END
 FROM fixture_recuperacao;
INSERT INTO public.operacoes_criacao_grupo_whatsapp(id,turma_id,nome_grupo,primeiro_aluno_id,primeira_matricula_id,primeiro_pagamento_id,status,tentativas,worker_id,lease_token,lease_expires_at,chamada_externa_iniciada_em,resultado,whatsapp_group_jid,grupo_whatsapp_id)
 SELECT criacao,turma,'Criacao sintetica '||n,aluno,matricula,pagamento,
 CASE WHEN n=1 THEN 'grupo_criado' ELSE estado END,CASE WHEN n=7 THEN 99 ELSE 1 END,
 CASE WHEN lease IS NOT NULL THEN worker END,CASE WHEN lease IS NOT NULL THEN token END,
 CASE lease WHEN 'valid' THEN '2099-01-01'::timestamptz WHEN 'expired' THEN '2020-01-01'::timestamptz END,
 CASE WHEN chamada OR n=1 THEN '2026-11-02 00:00+00'::timestamptz END,
 jsonb_build_object('fixture',n),CASE WHEN n IN (1,8) THEN '12036300000000'||n||'@g.us' END,
 CASE WHEN n=8 THEN grupo END
 FROM fixture_recuperacao WHERE n<=10;
COMMIT;
