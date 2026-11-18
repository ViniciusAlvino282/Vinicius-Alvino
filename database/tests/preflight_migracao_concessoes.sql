-- PRE-FLIGHT SOMENTE LEITURA para as migrations 19210000 e 19220000.
-- Pode ser executado no Supabase remoto para conferir o estado antes da janela.
-- Não cria, altera ou remove objetos e não altera dados.

-- 1. Histórico: confirmar a última versão registrada e se as migrations alvo já existem.
select version, name
from supabase_migrations.schema_migrations
where version >= '20261117000000'
order by version;

-- 2. Objetos que as migrations pendentes devem introduzir.
select
  to_regclass('public.operacoes_criacao_grupo_whatsapp') as tabela_criacao_grupo,
  to_regclass('public.turmas_grupos_whatsapp_uma_ativa_por_turma_uidx') as indice_um_grupo_ativo_por_turma,
  exists (
    select 1 from information_schema.columns
    where table_schema = 'public'
      and table_name = 'pagamentos'
      and column_name = 'grupo_id'
  ) as pagamentos_grupo_id_existe;

-- 3. RPCs introduzidas/alteradas pelas migrations.
select p.proname, pg_get_function_identity_arguments(p.oid) as argumentos
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in (
    'reservar_criacao_grupo_whatsapp',
    'confirmar_criacao_grupo_whatsapp',
    'reconciliar_criacao_grupo_whatsapp',
    'registrar_renovacao_acesso',
    'confirmar_inclusao_grupo_whatsapp',
    'reconciliar_operacao_grupo_whatsapp'
  )
order by p.proname, argumentos;

-- 4. Simula o backfill da 19210000 sem escrever dados.
-- Vínculos existentes são preservados, mas o estado do vínculo legado
-- correspondente acompanha grupos_whatsapp.ativo, como na versão de referência.
with effective_links as (
  select
    tg.turma_id,
    tg.grupo_whatsapp_id,
    case when g.id is not null then g.ativo else tg.ativo end as ativo
  from public.turmas_grupos_whatsapp tg
  left join public.grupos_whatsapp g
    on g.id = tg.grupo_whatsapp_id

  union all

  select g.turma_id, g.id, true
  from public.grupos_whatsapp g
  where g.turma_id is not null
    and g.ativo = true
    and not exists (
      select 1
      from public.turmas_grupos_whatsapp tg
      where tg.turma_id = g.turma_id
        and tg.grupo_whatsapp_id = g.id
    )
)
select turma_id, count(*) as grupos_ativos
from effective_links
where ativo = true
group by turma_id
having count(*) > 1
order by turma_id;

-- 5. Contagens operacionais para registrar o estado antes da migration.
select
  (select count(*) from public.grupos_whatsapp where turma_id is not null) as grupos_com_turma,
  (select count(*) from public.grupos_whatsapp where turma_id is not null and ativo) as grupos_ativos_com_turma,
  (select count(*) from public.turmas_grupos_whatsapp where ativo) as vinculos_ativos,
  (select count(*)
     from public.turmas_grupos_whatsapp tg
     join public.grupos_whatsapp g on g.id = tg.grupo_whatsapp_id
    where tg.ativo is distinct from g.ativo) as vinculos_com_estado_divergente;
