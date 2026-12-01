-- Proposta para homologação local; não é migration aplicada.
-- Executar somente após conferir definição e ACL atuais.
begin;
CREATE OR REPLACE FUNCTION public.crm_atualizar_usuario_acesso(p_usuario_id uuid, p_perfil text, p_ativo boolean, p_justificativa text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 -- Revalidar e manter um lock na linha do autor ate o fim da transacao.
 -- Em snapshot repetivel, uma alteracao concorrente do autor invalida a tentativa.
 perform 1
 from magika_private.usuarios_perfis
 where usuario_id=auth.uid() and perfil='administrador' and ativo
 for share;
 if not found then
  raise exception 'Acesso negado' using errcode='42501';
 end if;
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
end $function$;
commit;
