BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;
WITH fila AS (
 SELECT tipo,status,(agendada_para AT TIME ZONE 'America/Sao_Paulo')::date AS dia,tentativas,
 CASE WHEN worker_id IS NULL THEN NULL ELSE dense_rank() OVER (ORDER BY worker_id NULLS LAST)::int END AS worker_grupo,
 CASE WHEN lease_token IS NULL AND lease_expires_at IS NULL THEN 'ausente'
 WHEN lease_token IS NULL OR lease_expires_at IS NULL THEN 'incompleto'
 WHEN lease_expires_at<=transaction_timestamp() THEN 'expirado' ELSE 'vigente' END AS lease,
 envio_iniciado_em IS NOT NULL AS transporte_iniciado, enviada_em IS NOT NULL AS confirmacao_temporal,
 nullif(btrim(id_externo),'') IS NOT NULL AS id_externo,
 (tipo='acesso_proximo_vencimento' AND chave_evento ~ '^acesso_proximo_vencimento:[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$'
 AND (periodo_acesso_id IS NULL OR chave_evento='acesso_proximo_vencimento:'||periodo_acesso_id::text)) IS TRUE AS legado
 FROM public.notificacoes
), grupos AS (
 SELECT tipo,status,dia,tentativas,worker_grupo,lease,transporte_iniciado,confirmacao_temporal,id_externo,legado,count(*) total
 FROM fila GROUP BY 1,2,3,4,5,6,7,8,9,10
), rodadas AS (
 SELECT jobid,status,count(*) total,max(end_time) ultimo_fim FROM cron.job_run_details
 WHERE start_time>=transaction_timestamp()-interval '7 days' GROUP BY 1,2
)
SELECT jsonb_build_object(
 'coletado_em',transaction_timestamp(),'total',(SELECT count(*) FROM fila),
 'fila',(SELECT jsonb_agg(to_jsonb(g) ORDER BY tipo,dia,status,tentativas,worker_grupo) FROM grupos g),
 'migrations',(SELECT jsonb_agg(version ORDER BY version) FROM supabase_migrations.schema_migrations),
 'cron',(SELECT jsonb_agg(jsonb_build_object('id',jobid,'ativo',active,'agenda',schedule,'papel',username,
 'destino_atual',database=current_database(),'gerador',command ILIKE '%gerar_notificacoes_automaticas%',
 'reivindica',command ILIKE '%reivindicar_notificacoes%','proximo',command ILIKE '%acesso_proximo_vencimento%',
 'hash',md5(command),'execucoes_7d',(SELECT jsonb_agg(to_jsonb(x)-'jobid') FROM rodadas x WHERE x.jobid=j.jobid)) ORDER BY jobid) FROM cron.job j),
 'schemata',(SELECT jsonb_object_agg(nspname,jsonb_build_object('dono',pg_get_userbyid(nspowner),'anon_usage',has_schema_privilege('anon',oid,'usage'),'auth_usage',has_schema_privilege('authenticated',oid,'usage'),'service_usage',has_schema_privilege('service_role',oid,'usage'))) FROM pg_namespace WHERE nspname IN ('public','magika_private','integracao_privada')),
 'visibilidade_historico',has_table_privilege(current_user,'supabase_migrations.schema_migrations','SELECT')) AS m08;
ROLLBACK;
