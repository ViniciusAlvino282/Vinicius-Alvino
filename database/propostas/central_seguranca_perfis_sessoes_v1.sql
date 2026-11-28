-- Magika CRM: consulta de sessões próprias e administração controlada de papéis.
-- Não expõe IDs de sessão, tokens, IPs ou user agents.
create table if not exists magika_private.auditoria_acessos (
 id uuid primary key default gen_random_uuid(),
 administrador_id uuid not null references auth.users(id),
 usuario_alvo_id uuid not null references auth.users(id),
 perfil_anterior text not null,
 perfil_novo text not null,
 ativo_anterior boolean not null,
 ativo_novo boolean not null,
 justificativa text not null,
 created_at timestamptz not null default now()
);
revoke all on magika_private.auditoria_acessos from public,anon,authenticated;

create or replace function public.crm_consultar_minhas_sessoes()
returns jsonb language plpgsql security definer set search_path='' as $body$
declare v jsonb;
begin
 if auth.uid() is null or coalesce(magika_private.perfil(),'') not in ('administrador','operador') then
  raise exception 'Acesso negado' using errcode='42501';
 end if;
 select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) into v from(
  select s.created_at,s.updated_at,s.not_after,s.aal::text as nivel_autenticacao
  from auth.sessions s where s.user_id=auth.uid()
  order by s.updated_at desc limit 20
 )x;
 return v;
end $body$;

create or replace function public.crm_atualizar_usuario_acesso(
 p_usuario_id uuid,p_perfil text,p_ativo boolean,p_justificativa text
) returns jsonb language plpgsql security definer set search_path='' as $body$
declare atual magika_private.usuarios_perfis%rowtype; v jsonb;
begin
 if auth.uid() is null or coalesce(magika_private.perfil(),'')<>'administrador' then
  raise exception 'Acesso negado' using errcode='42501';
 end if;
 if p_usuario_id is null or p_usuario_id=auth.uid() or
    p_perfil is null or p_perfil not in ('administrador','operador') or p_ativo is null or
    p_justificativa is null or char_length(btrim(p_justificativa)) not between 10 and 500 then
  raise exception 'Parâmetros inválidos ou alteração de perfil próprio proibida' using errcode='22023';
 end if;
 -- Serializar mudanças administrativas e evitar remoção do último administrador.
 perform pg_catalog.pg_advisory_xact_lock(991027011);
 select * into atual from magika_private.usuarios_perfis where usuario_id=p_usuario_id for update;
 if not found then raise exception 'Usuário não encontrado' using errcode='P0002'; end if;
 if atual.perfil='administrador' and atual.ativo and
    (p_perfil<>'administrador' or not p_ativo) and
    (select count(*) from magika_private.usuarios_perfis where perfil='administrador' and ativo)<=1 then
  raise exception 'Não é permitido desativar o último administrador' using errcode='42501';
 end if;
 update magika_private.usuarios_perfis
 set perfil=p_perfil,ativo=p_ativo,updated_at=now()
 where usuario_id=p_usuario_id;
 insert into magika_private.auditoria_acessos(
  administrador_id,usuario_alvo_id,perfil_anterior,perfil_novo,ativo_anterior,ativo_novo,justificativa)
 values(auth.uid(),p_usuario_id,atual.perfil,p_perfil,atual.ativo,p_ativo,btrim(p_justificativa));
 select jsonb_build_object('usuario_id',p_usuario_id,'perfil',p_perfil,'ativo',p_ativo) into v;
 return v;
end $body$;

revoke all on function public.crm_consultar_minhas_sessoes() from public,anon;
revoke all on function public.crm_atualizar_usuario_acesso(uuid,text,boolean,text) from public,anon;
grant execute on function public.crm_consultar_minhas_sessoes() to authenticated;
grant execute on function public.crm_atualizar_usuario_acesso(uuid,text,boolean,text) to authenticated;
