-- Auditoria de preferências individuais e alterações administrativas de acesso.
create table if not exists magika_private.auditoria_preferencias_usuario (
 id uuid primary key default gen_random_uuid(),
 usuario_id uuid not null references auth.users(id),
 tema_anterior text,
 tema_novo text not null,
 fonte_anterior text,
 fonte_nova text not null,
 alterado_em timestamptz not null default now()
);
revoke all on magika_private.auditoria_preferencias_usuario from public,anon,authenticated;

create or replace function magika_private.auditar_preferencias_usuario()
returns trigger language plpgsql security definer set search_path='' as $body$
begin
 if tg_op='INSERT' or
  (old.tema,old.tamanho_fonte) is distinct from (new.tema,new.tamanho_fonte) then
  insert into magika_private.auditoria_preferencias_usuario(
   usuario_id,tema_anterior,tema_novo,fonte_anterior,fonte_nova
  ) values(new.usuario_id,case when tg_op='UPDATE' then old.tema else null end,
    new.tema,case when tg_op='UPDATE' then old.tamanho_fonte else null end,new.tamanho_fonte);
 end if;
 return new;
end $body$;
drop trigger if exists audit_magika_preferencias on magika_private.preferencias_usuario;
create trigger audit_magika_preferencias after insert or update
on magika_private.preferencias_usuario for each row
execute function magika_private.auditar_preferencias_usuario();

create or replace function public.crm_consultar_auditoria_acessos()
returns jsonb language plpgsql security definer set search_path='' as $body$
declare v jsonb;
begin
 if auth.uid() is null or coalesce(magika_private.perfil(),'')<>'administrador' then
  raise exception 'Acesso negado' using errcode='42501';
 end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc),'[]'::jsonb) into v
 from(
  select a.created_at,'usuarios_perfis'::text tabela,
    ('ALTERAR PERFIL: '||a.perfil_anterior||' → '||a.perfil_novo) as operacao,
    a.administrador_id as usuario_id,a.usuario_alvo_id as alvo_id
  from magika_private.auditoria_acessos a
  union all
  select p.alterado_em,'preferencias_usuario',
    ('PREFERÊNCIAS: '||p.tema_novo||' / '||p.fonte_nova),
    p.usuario_id,p.usuario_id
  from magika_private.auditoria_preferencias_usuario p
 )x;
 return v;
end $body$;
revoke all on function public.crm_consultar_auditoria_acessos() from public,anon;
grant execute on function public.crm_consultar_auditoria_acessos() to authenticated;
