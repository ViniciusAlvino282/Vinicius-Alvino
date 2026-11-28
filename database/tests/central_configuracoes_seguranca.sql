-- MAGIKA CRM: testes SQL de autorizacao. Executar com psql, como owner do banco.
-- Requer perfis ADM/operador e um bot; alteracoes integralmente revertidas.
\set ON_ERROR_STOP on
begin;
do $test$
declare v_adm uuid; v_oper uuid; v_bot uuid; v_base uuid; v_audit jsonb;
begin
 select usuario_id into strict v_adm from magika_private.usuarios_perfis where perfil='administrador' and ativo;
 select usuario_id into strict v_oper from magika_private.usuarios_perfis where perfil='operador' and ativo;
 select id into strict v_base from public.bots limit 1;
 if has_function_privilege('anon','public.crm_listar_bots()','EXECUTE')
    or has_table_privilege('authenticated','public.bots','SELECT')
    or has_table_privilege('authenticated','magika_private.usuarios_perfis','SELECT') then
    raise exception 'Permissoes diretas incorretas';
 end if;
 begin
  update magika_private.usuarios_perfis set perfil='administrador' where usuario_id=v_oper;
  raise exception 'Segundo administrador permitido';
 exception when unique_violation then null; end;
 perform set_config('request.jwt.claim.sub',v_adm::text,true);
 set local role authenticated;
 if public.crm_consultar_meu_perfil() <> '"administrador"'::jsonb then raise exception 'Perfil admin inesperado'; end if;
 perform public.crm_consultar_meu_perfil();
 perform public.crm_consultar_configuracoes_sistema();
 perform public.crm_atualizar_configuracoes_sistema('MAGIKA CRM teste','claro');
 perform public.crm_listar_bots();
 v_bot:=(public.crm_cadastrar_bot('Bot de homologacao',null)->>'id')::uuid;
 if v_bot is null then raise exception 'Bot nao cadastrado'; end if;
 perform public.crm_atualizar_bot(v_bot,'Bot teste 2',null);
 perform public.crm_consultar_configuracoes_bot(v_bot);
 perform public.crm_atualizar_configuracoes_bot(v_bot,4,45);
 perform public.crm_listar_notificacoes_configuradas(v_bot);
 perform public.crm_salvar_configuracao_notificacao(v_bot,'homologacao','Mensagem temporaria',7);
 perform public.crm_consultar_sessoes_bot(v_bot);
 perform public.crm_consultar_auditoria_configuracoes();
 v_audit:=public.crm_consultar_auditoria_configuracoes();
 if not exists(select 1 from jsonb_array_elements(v_audit) j where j->>'usuario_id'=v_adm::text and j->>'operacao'='UPDATE') then raise exception 'Sem auditoria'; end if;
 perform set_config('request.jwt.claim.sub',v_oper::text,true);
 if public.crm_consultar_meu_perfil() <> '"operador"'::jsonb then raise exception 'Perfil operador inesperado'; end if;
 perform public.crm_consultar_meu_perfil();
 perform public.crm_consultar_configuracoes_sistema();
 perform public.crm_listar_bots();
 perform public.crm_consultar_configuracoes_bot(v_bot);
 perform public.crm_listar_notificacoes_configuradas(v_bot);
 perform public.crm_consultar_sessoes_bot(v_bot);
 begin perform public.crm_atualizar_configuracoes_sistema('teste','claro'); raise exception 'Operador acessou funcao negada 0'; exception when insufficient_privilege then null; end;
 begin perform public.crm_cadastrar_bot('teste',null); raise exception 'Operador acessou funcao negada 1'; exception when insufficient_privilege then null; end;
 begin perform public.crm_atualizar_bot(v_bot,'teste',null); raise exception 'Operador acessou funcao negada 2'; exception when insufficient_privilege then null; end;
 begin perform public.crm_atualizar_configuracoes_bot(v_bot,3,30); raise exception 'Operador acessou funcao negada 3'; exception when insufficient_privilege then null; end;
 begin perform public.crm_salvar_configuracao_notificacao(v_bot,'teste','teste',7); raise exception 'Operador acessou funcao negada 4'; exception when insufficient_privilege then null; end;
 begin perform public.crm_consultar_auditoria_configuracoes(); raise exception 'Operador acessou funcao negada 5'; exception when insufficient_privilege then null; end;
 begin update public.auditoria_configuracoes set operacao='DELETE'; raise exception 'Operador editou auditoria'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
 begin perform public.crm_listar_bots(); raise exception 'Sem perfil acessou'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub','',true);
 begin perform public.crm_listar_bots(); raise exception 'Anon acessou'; exception when insufficient_privilege then null; end;
 reset role;
 update magika_private.usuarios_perfis set ativo=false where usuario_id=v_oper;
 perform set_config('request.jwt.claim.sub',v_oper::text,true);
 set local role authenticated;
 begin perform public.crm_listar_bots(); raise exception 'Desativado acessou'; exception when insufficient_privilege then null; end;
 reset role;
 update public.bots set telefone='+12025550101',ativo=true,habilitado_operacao=true where id=v_base;
 begin
  insert into public.bots(nome,telefone,ativo,habilitado_operacao) values('Outro bot de teste','+12025550102',true,true);
  raise exception 'Dois bots operacionais permitidos';
 exception when unique_violation then null; end;
 raise notice 'Homologacao SQL MAGIKA aprovada; rollback seguinte.';
end;
$test$;
rollback;
