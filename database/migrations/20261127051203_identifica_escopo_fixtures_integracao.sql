begin;
set local search_path = pg_catalog;

-- NULL identifica PRODUCAO. Um UUID identifica INTEGRACAO e referencia a
-- execucao privada existente. A chave derivada permite comparar os dois casos
-- em FKs compostas, sem depender do comportamento de MATCH SIMPLE com NULL.
create function integracao_privada.proteger_escopo_fixture()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and new.execucao_integracao_id is distinct from old.execucao_integracao_id then
    raise exception using errcode = '23514', message = 'O escopo da fixture e imutavel.';
  end if;
  new.chave_escopo_integracao := coalesce(
    new.execucao_integracao_id, '00000000-0000-0000-0000-000000000000'::uuid
  );
  return new;
end;
$$;
revoke all on function integracao_privada.proteger_escopo_fixture()
  from public, anon, authenticated, service_role, magika_integracao;

do $$
declare
  objetos constant text[] := array[
    'alunos', 'cursos', 'turmas', 'produtos', 'matriculas', 'pagamentos',
    'periodos_acesso', 'participacoes_grupo', 'grupos_whatsapp',
    'turmas_grupos_whatsapp', 'operacoes_criacao_grupo_whatsapp',
    'participantes_criacao_grupo_whatsapp', 'operacoes_grupo_whatsapp',
    'investigacoes_criacao_whatsapp', 'notificacoes',
    'curso_categorias', 'curso_modulos', 'curso_aulas',
    'curso_materiais', 'curso_midias', 'turma_encontros'
  ];
  tabelas regclass[] := array[]::regclass[];
  objeto text;
  vinculo record;
  acao_exclusao text;
  identidade_escopo text;
begin
  foreach objeto in array objetos loop
    tabelas := array_append(tabelas, format('public.%I', objeto)::regclass);
    execute format($ddl$
      alter table public.%I
        add column execucao_integracao_id uuid references integracao_privada.execucoes(id),
        add column chave_escopo_integracao uuid not null default '00000000-0000-0000-0000-000000000000',
        add constraint chave_escopo_integracao_consistente check
          (chave_escopo_integracao = coalesce(execucao_integracao_id, '00000000-0000-0000-0000-000000000000'::uuid)),
        add constraint execucao_integracao_valida check
          (execucao_integracao_id <> '00000000-0000-0000-0000-000000000000'::uuid),
        add constraint integracao_bloqueada check (execucao_integracao_id is null)
    $ddl$, objeto);

    execute format(
      'create trigger proteger_escopo_fixture before insert or update on public.%I for each row
       execute function integracao_privada.proteger_escopo_fixture()', objeto
    );
  end loop;

  -- Espelha os relacionamentos físicos existentes, inclusive os opcionais.
  -- SET NULL deve limpar somente o identificador, preservando o escopo.
  for vinculo in
    select c.conname, c.conrelid::regclass as origem, c.confrelid::regclass as destino,
      cardinality(c.conkey) as colunas_origem, cardinality(c.confkey) as colunas_destino,
      a.attname as coluna_origem, b.attname as coluna_destino, r.relname as tabela_destino,
      c.confdeltype, c.confupdtype, c.condeferrable, c.confmatchtype
    from pg_catalog.pg_constraint c
    join pg_catalog.pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
    join pg_catalog.pg_attribute b on b.attrelid = c.confrelid and b.attnum = c.confkey[1]
    join pg_catalog.pg_class r on r.oid = c.confrelid
    where c.contype = 'f'
      and (c.conrelid = any(tabelas) or c.confrelid = any(tabelas))
      and c.confrelid <> 'integracao_privada.execucoes'::regclass
    order by c.conrelid, c.conname
  loop
    if not (vinculo.origem = any(tabelas) and vinculo.destino = any(tabelas))
      or vinculo.colunas_origem <> 1 or vinculo.colunas_destino <> 1
      or vinculo.confupdtype <> 'a' or vinculo.condeferrable or vinculo.confmatchtype <> 's' then
      raise exception 'Relacionamento exige revisao de escopo: %.%', vinculo.origem, vinculo.conname;
    end if;

    identidade_escopo := 'escopo_id_' || vinculo.tabela_destino;
    if not exists (
      select 1 from pg_catalog.pg_constraint c
      where c.conrelid = vinculo.destino and c.conname = identidade_escopo
    ) then
      execute format(
        'alter table %s add constraint %I unique (%I, chave_escopo_integracao)',
        vinculo.destino, identidade_escopo, vinculo.coluna_destino
      );
    end if;

    acao_exclusao := case vinculo.confdeltype
      when 'a' then 'no action'
      when 'r' then 'restrict'
      when 'c' then 'cascade'
      when 'n' then format('set null (%I)', vinculo.coluna_origem)
    end;
    if acao_exclusao is null then
      raise exception 'Acao de exclusao exige revisao de escopo: %.%', vinculo.origem, vinculo.conname;
    end if;
    execute format(
      'alter table %s add constraint %I foreign key (%I, chave_escopo_integracao)
         references %s (%I, chave_escopo_integracao) on delete %s',
      vinculo.origem, 'escopo_' || vinculo.coluna_origem, vinculo.coluna_origem,
      vinculo.destino, vinculo.coluna_destino, acao_exclusao
    );
  end loop;
end;
$$;

commit;
