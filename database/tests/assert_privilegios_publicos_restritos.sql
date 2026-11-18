-- Verifica que anon/authenticated não receberam privilégios diretos
-- ou herdados por PUBLIC nos objetos do schema public.
-- Verifica também os privilégios padrão do papel postgres.

do $$
declare
  v_violacoes text;
begin
  select string_agg(format('%s: %s possui %s', c.relname, r.role_name, p.privilege), E'\n')
    into v_violacoes
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  cross join (values ('anon'), ('authenticated')) as r(role_name)
  cross join (values
    ('SELECT'), ('INSERT'), ('UPDATE'), ('DELETE'),
    ('TRUNCATE'), ('REFERENCES'), ('TRIGGER')
  ) as p(privilege)
  where n.nspname = 'public'
    and c.relkind in ('r', 'p', 'v', 'm')
    and has_table_privilege(r.role_name, c.oid, p.privilege);

  if v_violacoes is not null then
    raise exception 'Privilégios de tabela/view ainda concedidos:%', E'\n' || v_violacoes;
  end if;

  select string_agg(format('%s: %s possui privilégio em sequência', c.relname, r.role_name), E'\n')
    into v_violacoes
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  cross join (values ('anon'), ('authenticated')) as r(role_name)
  where n.nspname = 'public'
    and c.relkind = 'S'
    and (
      has_sequence_privilege(r.role_name, c.oid, 'USAGE')
      or has_sequence_privilege(r.role_name, c.oid, 'SELECT')
      or has_sequence_privilege(r.role_name, c.oid, 'UPDATE')
    );

  if v_violacoes is not null then
    raise exception 'Privilégios de sequência ainda concedidos:%', E'\n' || v_violacoes;
  end if;

  select string_agg(format('%s(%s): %s possui EXECUTE', p.proname,
      pg_get_function_identity_arguments(p.oid), r.role_name), E'\n')
    into v_violacoes
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  cross join (values ('anon'), ('authenticated')) as r(role_name)
  where n.nspname = 'public'
    and has_function_privilege(r.role_name, p.oid, 'EXECUTE');

  if v_violacoes is not null then
    raise exception 'EXECUTE ainda concedido a papel público:%', E'\n' || v_violacoes;
  end if;

  select string_agg(format('owner=%s tipo=%s grantee=%s privilégio=%s',
      d.defaclrole::regrole, d.defaclobjtype,
      coalesce(pg_get_userbyid(a.grantee), 'PUBLIC'), a.privilege_type), E'\n')
    into v_violacoes
  from pg_default_acl d
  cross join lateral aclexplode(d.defaclacl) a
  where d.defaclnamespace = 'public'::regnamespace
    and d.defaclrole = 'postgres'::regrole
    and a.grantee in (0::oid, 'anon'::regrole::oid, 'authenticated'::regrole::oid);

  if v_violacoes is not null then
    raise exception 'Privilégios padrão excessivos permanecem:%', E'\n' || v_violacoes;
  end if;

  if not has_function_privilege('service_role',
      'public.ativar_matricula_apos_pagamento()', 'EXECUTE') then
    raise exception 'service_role perdeu EXECUTE em ativar_matricula_apos_pagamento';
  end if;

  if exists (
    select 1 from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and c.relkind in ('r', 'p')
      and not c.relrowsecurity
  ) then
    raise exception 'Existe tabela publica sem RLS habilitado';
  end if;
end;
$$;

select
  'APROVADO: anon/authenticated sem privilégios em objetos public; service_role preservado; RLS habilitado' as resultado;
