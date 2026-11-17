-- Remove somente a fixture deterministica de backfill do banco local.
begin;

delete from public.turmas_grupos_whatsapp
where turma_id = 'a1000000-0000-4000-8000-000000000002'
  and grupo_whatsapp_id = 'a1000000-0000-4000-8000-000000000003';

delete from public.grupos_whatsapp
where id = 'a1000000-0000-4000-8000-000000000003';

delete from public.turmas
where id = 'a1000000-0000-4000-8000-000000000002';

delete from public.cursos
where id = 'a1000000-0000-4000-8000-000000000001';

commit;
