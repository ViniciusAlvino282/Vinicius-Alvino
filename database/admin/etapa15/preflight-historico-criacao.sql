-- Executar futuramente em sessao somente leitura, antes da aplicacao do candidato H1.
SELECT o.id AS operacao_id, o.turma_id, o.status,
       CASE WHEN o.resultado ? 'reconciliacao'
            THEN 'recibo_sem_inicio_comprovado'
            ELSE 'estado_sem_inicio_comprovado' END AS motivo
FROM public.operacoes_criacao_grupo_whatsapp o
WHERE (to_jsonb(o)->>'execucao_integracao_id') IS NULL
  AND o.chamada_externa_iniciada_em IS NULL
  AND (o.resultado ? 'reconciliacao' OR o.status IN ('grupo_criado','concluida'))
  AND NOT coalesce(
    o.status = 'falha' AND o.whatsapp_group_jid IS NULL
    AND o.resultado->'reconciliacao'->>'consulta_conclusiva' = 'true'
    AND o.resultado->'reconciliacao'->>'grupo_encontrado' = 'false',false)
ORDER BY o.turma_id,o.id;
