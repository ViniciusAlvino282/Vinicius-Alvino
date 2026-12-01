BEGIN;

INSERT INTO public.alunos (id, nome)
VALUES ('a1000000-0000-4000-8000-000000000004', 'Aluno fictício');

INSERT INTO public.produtos (id, curso_id, turma_id, nome, tipo, preco, duracao_dias)
VALUES ('a1000000-0000-4000-8000-000000000005', 'a1000000-0000-4000-8000-000000000001',
        'a1000000-0000-4000-8000-000000000002', 'Renovação fictícia', 'periodo_acesso', 10, 15);

UPDATE public.grupos_whatsapp
SET turma_id = NULL, autorizado = true, disponivel_no_whatsapp = true, modo_operacao = 'operacao_controlada'
WHERE id = 'a1000000-0000-4000-8000-000000000003';

UPDATE public.turmas_grupos_whatsapp SET ativo = true
WHERE turma_id = 'a1000000-0000-4000-8000-000000000002'
  AND grupo_whatsapp_id = 'a1000000-0000-4000-8000-000000000003';

INSERT INTO public.periodos_acesso (aluno_id, grupo_id, inicio_em, termina_em, status)
VALUES ('a1000000-0000-4000-8000-000000000004', 'a1000000-0000-4000-8000-000000000003',
        now() - interval '1 day', now() + interval '10 days', 'ativo');

SELECT pagamento_id IS NOT NULL
FROM public.registrar_renovacao_acesso(
  'a1000000-0000-4000-8000-000000000004',
  'a1000000-0000-4000-8000-000000000003',
  'a1000000-0000-4000-8000-000000000005',
  'manual', 'etapa15-vinculo-ficticio'
);

ROLLBACK;
