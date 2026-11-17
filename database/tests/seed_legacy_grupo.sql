-- Seed controlado para validar o backfill da migration de grupos.
-- Somente dados ficticios no PostgreSQL local isolado. Nao usa WhatsApp.
begin;

insert into public.cursos (id, nome, formato)
values (
  'a1000000-0000-4000-8000-000000000001',
  'CURSO FIXTURE BACKFILL LOCAL',
  'turma'
);

insert into public.turmas (
  id, curso_id, nome, data_inicio, data_fim, status, inicio_em, fuso_horario
) values (
  'a1000000-0000-4000-8000-000000000002',
  'a1000000-0000-4000-8000-000000000001',
  'TURMA FIXTURE BACKFILL LOCAL',
  current_date,
  current_date + 30,
  'ativa',
  pg_catalog.now(),
  'America/Recife'
);

insert into public.grupos_whatsapp (
  id, turma_id, nome, whatsapp_group_id, ativo, autorizado,
  disponivel_no_whatsapp, modo_operacao
) values (
  'a1000000-0000-4000-8000-000000000003',
  'a1000000-0000-4000-8000-000000000002',
  'GRUPO LEGADO FIXTURE BACKFILL',
  '120363099999999991@g.us',
  true,
  false,
  false,
  'somente_leitura'
);

commit;
