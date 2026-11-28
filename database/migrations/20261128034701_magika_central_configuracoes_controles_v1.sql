-- MAGIKA CRM — proposta de preferências e controle administrativo.
-- NÃO conectar o executor WhatsApp a uma solicitação apenas aprovada.
-- Somente RPCs conferem auth.uid() e perfil calculado no banco.
create table if not exists magika_private.preferencias_usuario (
 usuario_id uuid primary key references auth.users(id) on delete cascade,
 tema text not null default 'claro' check (tema in ('claro','escuro')),
 tamanho_fonte text not null default 'normal' check (tamanho_fonte in ('normal','grande','extra_grande')),
 updated_at timestamptz not null default now()
);
revoke all on magika_private.preferencias_usuario from public,anon,authenticated;
create table if not exists magika_private.solicitacoes_reinicio_bot (
 id uuid primary key default gen_random_uuid(),
 bot_id uuid not null references public.bots(id) on delete restrict,
 solicitante_id uuid not null references auth.users(id),
 justificativa text not null check (char_length(btrim(justificativa)) between 10 and 500),
 status text not null default 'pendente_aprovacao'
   check (status in ('pendente_aprovacao','aprovada','rejeitada','cancelada')),
 decidido_por uuid references auth.users(id),
 decisao_em timestamptz,
 motivo_decisao text,
 created_at timestamptz not null default now(),
 check ((status='pendente_aprovacao' and decidido_por is null and decisao_em is null)
     or (status<>'pendente_aprovacao' and decidido_por is not null and decisao_em is not null))
);
create unique index if not exists magika_solic_reinicio_bot_unica_pendente
on magika_private.solicitacoes_reinicio_bot(bot_id) where status='pendente_aprovacao';
revoke all on magika_private.solicitacoes_reinicio_bot from public,anon,authenticated;

create or replace function public.crm_consultar_preferencias_pessoais()
returns jsonb language plpgsql security definer set search_path='' as $body$
declare v jsonb;
begin
 if auth.uid() is null or coalesce(magika_private.perfil(),'') not in ('administrador','operador') then
  raise exception 'Acesso negado' using errcode='42501';
 end if;
 select jsonb_build_object('tema',p.tema,'tamanho_fonte',p.tamanho_fonte)
 into v from magika_private.preferencias_usuario p where p.usuario_id=auth.uid();
 return coalesce(v,'{"tema":"claro","tamanho_fonte":"normal"}'::jsonb);
end $body$;

create or replace function public.crm_salvar_preferencias_pessoais(p_tema text,p_tamanho_fonte text)
returns jsonb language plpgsql security definer set search_path='' as $body$
declare v jsonb;
begin
 if auth.uid() is null or coalesce(magika_private.perfil(),'') not in ('administrador','operador') then
  raise exception 'Acesso negado' using errcode='42501';
 end if;
 if p_tema is null or p_tema not in ('claro','escuro') or
    p_tamanho_fonte is null or p_tamanho_fonte not in ('normal','grande','extra_grande') then
  raise exception 'Preferências inválidas' using errcode='22023';
 end if;
 insert into magika_private.preferencias_usuario(usuario_id,tema,tamanho_fonte)
 values(auth.uid(),p_tema,p_tamanho_fonte)
 on conflict(usuario_id) do update set tema=excluded.tema,tamanho_fonte=excluded.tamanho_fonte,updated_at=now()
 where (magika_private.preferencias_usuario.tema,magika_private.preferencias_usuario.tamanho_fonte)
 is distinct from (excluded.tema,excluded.tamanho_fonte);
 return public.crm_consultar_preferencias_pessoais();
end $body$;

create or replace function public.crm_atualizar_parametros_gerais(p_idioma text,p_fuso_horario text)
returns jsonb language plpgsql security definer set search_path='' as $body$
declare v jsonb;
begin
 if auth.uid() is null or coalesce(magika_private.perfil(),'')<>'administrador' then
  raise exception 'Acesso negado' using errcode='42501';
 end if;
 if p_idioma is null or p_idioma not in ('pt-BR','en-US') or
    p_fuso_horario is null or not exists (
     select 1 from pg_catalog.pg_timezone_names where name=p_fuso_horario
    ) then raise exception 'Idioma ou fuso inválido' using errcode='22023';
 end if;
 update public.configuracoes_sistema
 set idioma=p_idioma,fuso_horario=p_fuso_horario where id=1
 returning to_jsonb(configuracoes_sistema) into v;
 return v;
end $body$;

create or replace function public.crm_solicitar_reinicio_bot(p_bot_id uuid,p_justificativa text)
returns jsonb language plpgsql security definer set search_path='' as $body$
declare v jsonb;
begin
 if auth.uid() is null or coalesce(magika_private.perfil(),'') not in ('administrador','operador') then
  raise exception 'Acesso negado' using errcode='42501';
 end if;
 if p_bot_id is null or p_justificativa is null or char_length(btrim(p_justificativa)) not between 10 and 500 then
  raise exception 'Informe bot e justificativa entre 10 e 500 caracteres' using errcode='22023';
 end if;
 insert into magika_private.solicitacoes_reinicio_bot(bot_id,solicitante_id,justificativa)
 values(p_bot_id,auth.uid(),btrim(p_justificativa))
 returning jsonb_build_object('id',id,'bot_id',bot_id,'status',status,'created_at',created_at) into v;
 return v;
end $body$;

create or replace function public.crm_listar_solicitacoes_reinicio_bot(p_limite integer default 50)
returns jsonb language plpgsql security definer set search_path='' as $body$
declare v jsonb;
begin
 if auth.uid() is null or coalesce(magika_private.perfil(),'') not in ('administrador','operador') then
  raise exception 'Acesso negado' using errcode='42501';
 end if;
 if p_limite is null or p_limite < 1 or p_limite>100 then
  raise exception 'Limite inválido' using errcode='22023';
 end if;
 select coalesce(jsonb_agg(to_jsonb(t)),'[]'::jsonb) into v from (
  select s.id,s.bot_id,b.nome as bot,s.status,s.justificativa,s.created_at,
    s.decisao_em,s.motivo_decisao,s.solicitante_id,s.decidido_por
  from magika_private.solicitacoes_reinicio_bot s
  join public.bots b on b.id=s.bot_id
  where magika_private.perfil()='administrador' or s.solicitante_id=auth.uid()
  order by s.created_at desc limit p_limite
 )t;
 return v;
end $body$;

create or replace function public.crm_decidir_reinicio_bot(p_solicitacao_id uuid,p_aprovar boolean,p_justificativa text default null)
returns jsonb language plpgsql security definer set search_path='' as $body$
declare v jsonb;
begin
 if auth.uid() is null or coalesce(magika_private.perfil(),'')<>'administrador' then
  raise exception 'Acesso negado' using errcode='42501';
 end if;
 if p_solicitacao_id is null or p_aprovar is null then
  raise exception 'Parâmetros obrigatórios' using errcode='22023';
 end if;
 update magika_private.solicitacoes_reinicio_bot
 set status=case when p_aprovar then 'aprovada' else 'rejeitada' end,
     decidido_por=auth.uid(),decisao_em=now(),motivo_decisao=nullif(btrim(p_justificativa),'')
 where id=p_solicitacao_id and status='pendente_aprovacao'
 returning jsonb_build_object('id',id,'status',status,'decisao_em',decisao_em) into v;
 if v is null then raise exception 'Solicitação não pendente ou não encontrada' using errcode='P0002'; end if;
 return v;
end $body$;

create or replace function public.crm_listar_usuarios_acesso()
returns jsonb language plpgsql security definer set search_path='' as $body$
declare v jsonb;
begin
 if auth.uid() is null or coalesce(magika_private.perfil(),'')<>'administrador' then
  raise exception 'Acesso negado' using errcode='42501';
 end if;
 select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) into v from (
   select p.usuario_id, u.email, p.perfil,p.ativo,p.updated_at
   from magika_private.usuarios_perfis p join auth.users u on u.id=p.usuario_id
   order by u.email limit 200
 )x;
 return v;
end $body$;

revoke all on function public.crm_consultar_preferencias_pessoais() from public,anon;
revoke all on function public.crm_salvar_preferencias_pessoais(text,text) from public,anon;
revoke all on function public.crm_atualizar_parametros_gerais(text,text) from public,anon;
revoke all on function public.crm_solicitar_reinicio_bot(uuid,text) from public,anon;
revoke all on function public.crm_listar_solicitacoes_reinicio_bot(integer) from public,anon;
revoke all on function public.crm_decidir_reinicio_bot(uuid,boolean,text) from public,anon;
revoke all on function public.crm_listar_usuarios_acesso() from public,anon;
grant execute on function public.crm_consultar_preferencias_pessoais() to authenticated;
grant execute on function public.crm_salvar_preferencias_pessoais(text,text) to authenticated;
grant execute on function public.crm_atualizar_parametros_gerais(text,text) to authenticated;
grant execute on function public.crm_solicitar_reinicio_bot(uuid,text) to authenticated;
grant execute on function public.crm_listar_solicitacoes_reinicio_bot(integer) to authenticated;
grant execute on function public.crm_decidir_reinicio_bot(uuid,boolean,text) to authenticated;
grant execute on function public.crm_listar_usuarios_acesso() to authenticated;
-- A aprovação NUNCA dispara reinício; executor deve ter fluxo separado.
