BEGIN;
DO $$ BEGIN
 IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' THEN RAISE EXCEPTION 'Banco descartavel obrigatorio'; END IF;
END $$;
INSERT INTO public.configuracoes_sistema(id) VALUES (1) ON CONFLICT DO NOTHING;
INSERT INTO public.bots(id,nome,telefone,ativo,habilitado_operacao)
 VALUES ('cc010000-0000-4000-8000-000000000001','Bot H1 fixture','+5581999900950',true,true);
INSERT INTO public.configuracoes_bot(bot_id,limite_tentativas) VALUES ('cc010000-0000-4000-8000-000000000001',3)
 ON CONFLICT(bot_id) DO UPDATE SET limite_tentativas=excluded.limite_tentativas;
INSERT INTO public.grupos_whatsapp(id,nome) VALUES('cc020000-0000-4000-8000-000000000001','Grupo H1 fixture');
WITH alunos AS (
 INSERT INTO public.alunos(nome) VALUES('Aluno H1 Um'),('Aluno H1 Dois'),('Aluno H1 Tres') RETURNING id
), ord AS (SELECT id,row_number() over (ORDER BY id) AS n FROM alunos)
INSERT INTO public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,status,tentativas,ultimo_erro)
SELECT id,'cc020000-0000-4000-8000-000000000001','remover',CASE n WHEN 1 THEN 'falha' WHEN 2 THEN 'indeterminada' ELSE 'cancelada' END,3,
 CASE WHEN n=3 THEN 'validade_contratual_vencida' END FROM ord;
COMMIT;
