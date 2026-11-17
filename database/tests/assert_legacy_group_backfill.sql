-- Confirma que a migration criou o vinculo ativo a partir do grupo legado.
do $assert$
begin
  if not exists (
    select 1
    from public.turmas_grupos_whatsapp
    where turma_id = 'a1000000-0000-4000-8000-000000000002'
      and grupo_whatsapp_id = 'a1000000-0000-4000-8000-000000000003'
      and ativo = true
  ) then
    raise exception 'FALHA: backfill nao criou o vinculo ativo esperado.';
  end if;

  if (
    select count(*)
    from public.turmas_grupos_whatsapp
    where turma_id = 'a1000000-0000-4000-8000-000000000002'
      and ativo = true
  ) <> 1 then
    raise exception 'FALHA: fixture terminou com quantidade inesperada de grupos ativos.';
  end if;

  raise notice 'APROVADO: backfill do grupo legado criou um unico vinculo ativo.';
end;
$assert$;
