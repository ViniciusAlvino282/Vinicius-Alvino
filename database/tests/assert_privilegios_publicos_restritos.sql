-- Verifica que anon/authenticated não receberam privilégios diretos
-- ou herdados por PUBLIC nos objetos do schema public.
-- Também verifica privilégios padrão de postgres e supabase_admin (quando existe).

do $$
declare
  v_violacoes text;
  v_role_supabase_admin oid := to_regrole('supabase_admin');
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
    and (
      d.defaclrole = 'postgres'::regrole
      or (v_role_supabase_admin is not null and d.defaclrole = v_role_supabase_admin)
    )
    and a.grantee in (0, 'anon'::regrole::oid, 'authenticated'::regrole::oid);

  if v_violacoes is not null then
    raise exception 'Privilégios padrão excessivos permanecem:%', E'\n' || v_violacoes;
  end if;
end;
$$;

select
  'APROVADO: anon/authenticated sem privilégios em objetos public e sem grants padrão' as resultado;
