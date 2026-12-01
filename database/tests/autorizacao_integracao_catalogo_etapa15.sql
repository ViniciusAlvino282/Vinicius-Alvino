
begin;
insert into auth.users(id) values
  ('a1400000-0000-4000-8000-000000000001'),('a1400000-0000-4000-8000-000000000002'),
  ('a1400000-0000-4000-8000-000000000003'),('a1400000-0000-4000-8000-000000000004');
insert into integracao_privada.identidades(usuario_id,papel)
select u.id,case when right(u.id::text,1)='1' then 'administrador' else 'executor' end
from auth.users u where right(u.id::text,1) in ('1','2','3');

do $$
declare
  v jsonb := '{"user_id":"a1400000-0000-4000-8000-000000000002","claims":{"role":"authenticated","user_metadata":{"role":"service_role","papel":"administrador"}}}';
begin
  if integracao_privada.custom_access_token_hook(v)->'claims'->>'role' <> 'magika_integracao'
     or integracao_privada.custom_access_token_hook(v || '{"user_id":"a1400000-0000-4000-8000-000000000004"}')->'claims'->>'role' <> 'authenticated'
     then raise exception 'Hook alterou papel incorretamente'; end if;
  if has_schema_privilege('magika_integracao','integracao_privada','USAGE')
    or has_function_privilege('authenticated','public.verificar_execucao_integracao(uuid)','EXECUTE')
    or has_function_privilege('magika_integracao','public.reivindicar_inclusao_especifica_grupo_whatsapp(uuid,uuid,integer)','EXECUTE')
    or exists (select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
      where n.nspname='public' and c.relkind in ('r','p','v','m','f')
      and (has_table_privilege('magika_integracao',c.oid,'SELECT,INSERT,UPDATE,DELETE')
        or has_any_column_privilege('magika_integracao',c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then
    raise exception 'Papel de integracao possui acesso incompat?vel';
  end if;
end $$;

-- O CRM atual usa RPCs, não grants diretos sobre turmas.
insert into magika_private.usuarios_perfis(usuario_id,perfil,ativo) values
 ('a1400000-0000-4000-8000-000000000002','administrador',true),
 ('a1400000-0000-4000-8000-000000000004','operador',true);
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"a1400000-0000-4000-8000-000000000002","role":"authenticated"}',true);
do $$ begin
  begin
    perform public.crm_consultar_meu_perfil();
    raise exception 'JWT antigo acessou CRM';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.crm_dashboard_snapshot();
    raise exception 'JWT antigo acessou dashboard';
  exception when insufficient_privilege then null;
  end;
  begin
    perform 1 from public.turmas;
    raise exception 'Acesso direto a turmas concedido';
  exception when insufficient_privilege then null;
  end;
end $$;
select set_config('request.jwt.claims','{"sub":"a1400000-0000-4000-8000-000000000004","role":"authenticated"}',true);
do $$ begin
  if public.crm_consultar_meu_perfil() is distinct from to_jsonb('operador'::text) then
    raise exception 'Operador legitimo bloqueado';
  end if;
  perform public.crm_dashboard_snapshot();
end $$;
reset role;

do $$
begin
  if exists (select 1 from pg_roles where rolname='magika_integracao'
    and (rolcanlogin or rolinherit or rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolreplication))
    or exists (select 1 from pg_auth_members m join pg_roles r on r.oid=m.member
      where r.rolname='magika_integracao')
    or has_schema_privilege('magika_integracao','public','CREATE')
    or exists (select 1 from pg_roles r where r.rolname in ('authenticated','service_role','postgres','magika_integracao_api')
      and pg_has_role('magika_integracao',r.oid,'SET'))
    or exists (select 1 from pg_roles r where r.rolname='authenticator'
      and (not pg_has_role(r.oid,'magika_integracao','SET')
        or pg_has_role(r.oid,'magika_integracao','USAGE')))
    or exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
      where n.nspname='public' and has_function_privilege('magika_integracao',p.oid,'EXECUTE')
        and p.oid::regprocedure not in (
          'public.verificar_execucao_integracao(uuid)'::regprocedure,
          'public.criar_execucao_integracao(uuid,text)'::regprocedure,
          'public.autorizar_executor_integracao(uuid,uuid,timestamptz)'::regprocedure,
          'public.revogar_executor_integracao(uuid,uuid,text)'::regprocedure,
          'public.solicitar_encerramento_integracao(uuid)'::regprocedure
        )) then
    raise exception 'A auditoria encontrou privilegios indevidos no papel dedicado';
  end if;
  raise notice 'ACL: atributos, memberships e RPCs efetivas do papel dedicado verificados';
  if exists (select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
      where n.nspname='public' and c.relkind in ('v','m')
        and has_table_privilege('authenticated',c.oid,'SELECT')
        and not coalesce(c.reloptions @> array['security_invoker=true'],false))
 then
    raise exception 'O schema local oferece um caminho alternativo de acesso com authenticated';
  end if;
end $$;

set local role magika_integracao;
select set_config('request.jwt.claims','{"sub":"a1400000-0000-4000-8000-000000000001","role":"magika_integracao"}',true);
do $$
declare
  a constant uuid := 'a1400000-0000-4000-8000-000000000011';
  b constant uuid := 'a1400000-0000-4000-8000-000000000012';
  exp constant timestamptz := clock_timestamp()+interval '1 hour';
  id uuid;
begin
  perform public.criar_execucao_integracao(a,'Execucao A');
  perform public.criar_execucao_integracao(b,'Execucao B');
  if public.criar_execucao_integracao(a,'Execucao A')<>a then raise exception 'Reenvio de criacao falhou'; end if;
  id:=public.autorizar_executor_integracao(a,'a1400000-0000-4000-8000-000000000002',exp);
  if public.autorizar_executor_integracao(a,'a1400000-0000-4000-8000-000000000002',exp) <> id then
    raise exception 'Reenvio de autorizacao falhou';
  end if;
  perform public.autorizar_executor_integracao(b,'a1400000-0000-4000-8000-000000000003',exp);
  begin
    perform public.autorizar_executor_integracao(a,'a1400000-0000-4000-8000-000000000001',exp);
    raise exception 'Administrador obteve papel executor';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;
-- Estado ativa apenas no teste de ACL. Ainda nao existe ativacao por RPC.
update integracao_privada.execucoes set status='ativa';
set local role magika_integracao;

do $$
declare
  a constant uuid := 'a1400000-0000-4000-8000-000000000011';
  b constant uuid := 'a1400000-0000-4000-8000-000000000012';
  outra uuid;
begin
  begin
    perform public.verificar_execucao_integracao(a);
    raise exception 'Administrador executou sem papel correspondente';
  exception when insufficient_privilege then null;
  end;
  for i in 2..4 loop
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub','a1400000-0000-4000-8000-00000000000'||i,
        'role','magika_integracao','user_metadata',jsonb_build_object('papel','administrador'))::text,true);
    if i<>4 then
      if not public.verificar_execucao_integracao(case when i=2 then a else b end) then
        raise exception 'Executor legitimo rejeitado';
      end if;
    end if;
    outra:=case when i=2 then b else a end;
    begin
      perform public.verificar_execucao_integracao(outra);
      raise exception 'Execucao alheia aceita';
    exception when insufficient_privilege then null;
    end;
    begin
      perform public.criar_execucao_integracao(gen_random_uuid(),'Criacao indevida');
      raise exception 'Executor conseguiu criar execucao';
    exception when insufficient_privilege then null;
    end;
  end loop;
end $$;

select set_config('request.jwt.claims','{"sub":"a1400000-0000-4000-8000-000000000001","role":"magika_integracao"}',true);
select public.revogar_executor_integracao('a1400000-0000-4000-8000-000000000011','a1400000-0000-4000-8000-000000000002','controle local');
select public.solicitar_encerramento_integracao('a1400000-0000-4000-8000-000000000012');
do $$
begin
  for i in 2..3 loop
    perform set_config('request.jwt.claims',jsonb_build_object('sub','a1400000-0000-4000-8000-00000000000'||i,
      'role','magika_integracao')::text,true);
    begin
      perform public.verificar_execucao_integracao(('a1400000-0000-4000-8000-00000000001'||(i-1))::uuid);
      raise exception 'Autorizacao sobreviveu a revogacao ou encerramento';
    exception when insufficient_privilege then null;
    end;
  end loop;
  raise notice 'ACL: execucoes A e B isoladas; identidade desconhecida, administracao cruzada, revogacao e encerramento verificados';
end $$;

reset role;
update integracao_privada.execucoes set status='ativa' where id='a1400000-0000-4000-8000-000000000012';
update integracao_privada.autorizacoes set autorizada_em=clock_timestamp()-interval '2 days',
  valida_ate=clock_timestamp()-interval '1 day' where execucao_id='a1400000-0000-4000-8000-000000000012';
set local role magika_integracao;
do $$
begin
  begin
    perform public.verificar_execucao_integracao('a1400000-0000-4000-8000-000000000012');
    raise exception 'Autorizacao expirada foi aceita';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.autorizar_executor_integracao('a1400000-0000-4000-8000-000000000012',
      'a1400000-0000-4000-8000-000000000003',clock_timestamp()+interval '1 day');
    raise exception 'Executor autorizou a si proprio';
  exception when insufficient_privilege then null;
  end;
  raise notice 'ACL: vencimento e tentativa de autoautorizacao bloqueados';
end $$;
rollback;
