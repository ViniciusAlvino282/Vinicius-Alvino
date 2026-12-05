-- Somente laboratório descartável após as duas migrations.
BEGIN;
DO $teste$
DECLARE
 ator constant uuid := 'a8060000-0000-4000-8000-000000000001';
 aluno constant uuid := 'a8060000-0000-4000-8000-000000000002';
 grupo constant uuid := 'a8060000-0000-4000-8000-000000000003';
 periodo constant uuid := 'a8060000-0000-4000-8000-000000000004';
 renovacao constant uuid := 'a8060000-0000-4000-8000-000000000005';
 dia date := (now() AT TIME ZONE 'America/Sao_Paulo')::date+1;
 referencia timestamptz := ((dia-1)+time '12:00') AT TIME ZONE 'America/Sao_Paulo';
 marco uuid; sobreposto uuid; cfg jsonb; v jsonb; total integer;
BEGIN
 INSERT INTO auth.users(id) VALUES(ator);
 INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo) VALUES(ator,'operador',true);
 INSERT INTO public.alunos(id,nome,telefone) VALUES(aluno,'Aluno sintético M08','+558190012806');
 INSERT INTO public.grupos_whatsapp(id,nome,whatsapp_group_id,ativo,autorizado,disponivel_no_whatsapp,modo_operacao)
 VALUES(grupo,'Grupo sintético M08','120363790900008006@g.us',true,true,true,'operacao_controlada');
 INSERT INTO public.periodos_acesso(id,aluno_id,grupo_id,inicio_em,termina_em,status)
 VALUES(periodo,aluno,grupo,((dia-3)+time '09:00') AT TIME ZONE 'America/Sao_Paulo',((dia+2)+time '01:00') AT TIME ZONE 'America/Sao_Paulo','ativo');
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',ator,'role','authenticated')::text,true);
 SET LOCAL ROLE authenticated;
 cfg:=public.crm_marcos_horarios_consultar();
 IF cfg->>'horario_padrao' IS DISTINCT FROM '08:00:00' OR cfg->>'janela_ativa' IS DISTINCT FROM 'true' OR cfg->>'janela_fim' IS DISTINCT FROM '20:00:00' THEN
  RAISE EXCEPTION 'Falha nos padrões';
 END IF;
 BEGIN
  PERFORM public.crm_marcos_horarios_salvar(1,'21:00',true,'08:00','20:00');
  RAISE EXCEPTION 'Aceitou padrão fora da janela';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 v:=public.crm_marco_notificacao_salvar(NULL,NULL,'D-2',7,ARRAY[2],NULL,true);
 marco:=(v->>'id')::uuid;
 SELECT jsonb_array_length(public.crm_marcos_notificacao_simular(dia)) INTO total;
 IF total<>1 THEN RAISE EXCEPTION 'Projeção consolidada vazia ou duplicada'; END IF;
 IF public.crm_marcos_notificacao_simular(dia+2)<>'[]'::jsonb THEN RAISE EXCEPTION 'D0 incluído'; END IF;
 BEGIN
  PERFORM public.crm_marco_notificacao_horario_salvar(marco,1,'07:00');
  RAISE EXCEPTION 'Aceitou marco ativo fora da janela';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 PERFORM public.crm_marcos_horarios_salvar(1,'08:00',false,'08:00','20:00');
 PERFORM public.crm_marco_notificacao_horario_salvar(marco,1,'07:00');
 BEGIN
  PERFORM public.crm_marcos_horarios_salvar(2,'08:00',true,'08:00','20:00');
  RAISE EXCEPTION 'Janela incompatível ativada';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 PERFORM public.crm_marco_notificacao_horario_salvar(marco,2,NULL);
 cfg:=public.crm_marcos_horarios_salvar(2,'09:00',true,'08:00','20:00');
 IF cfg->>'revisao'<>'3' THEN RAISE EXCEPTION 'Revisão incorreta'; END IF;
 BEGIN
  PERFORM public.crm_marco_notificacao_horario_salvar(marco,2,'20:00');
  RAISE EXCEPTION 'Aceitou revisão obsoleta';
 EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN
  PERFORM public.crm_marco_notificacao_salvar(NULL,NULL,'Inválido',7,ARRAY[2],'Variável {desconhecida}',true);
  RAISE EXCEPTION 'Aceitou variável não suportada';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 v:=public.crm_marco_notificacao_salvar(NULL,NULL,'Sobreposição',7,ARRAY[2],'Olá {nome_aluno}, restam {dias_restantes} dias',true);
 sobreposto:=(v->>'id')::uuid;
 IF (SELECT count(*) FROM jsonb_array_elements(public.crm_marcos_notificacao_simular(dia)) j WHERE j->>'estado'='conflito')<>2 THEN
  RAISE EXCEPTION 'Conflito parcial ou escolhido silenciosamente';
 END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.crm_marcos_notificacao_simular(dia)) j
 WHERE j->>'marco_id'=sobreposto::text AND j->>'origem_modelo'='personalizado') THEN
  RAISE EXCEPTION 'Origem do modelo personalizado ausente';
 END IF;
 PERFORM public.crm_marco_notificacao_salvar(sobreposto,1,'Sobreposição',7,ARRAY[2],'Olá {nome_aluno}, restam {dias_restantes} dias',false);
 RESET ROLE;
 IF NOT EXISTS (SELECT 1 FROM magika_private.projetar_marcos_notificacao(dia,referencia) p
 WHERE p.marco_id=marco AND p.estado='previsto' AND (p.horario AT TIME ZONE 'America/Sao_Paulo')::time='09:00') THEN
  RAISE EXCEPTION 'Horário herdado, fuso ou estado inválidos';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM magika_private.projetar_marcos_notificacao(dia,(dia+time '12:00') AT TIME ZONE 'America/Sao_Paulo') p
 WHERE p.marco_id=marco AND p.estado='horario_passado') THEN RAISE EXCEPTION 'Horário passado liberado'; END IF;
 INSERT INTO public.periodos_acesso(id,aluno_id,grupo_id,renovado_de,inicio_em,termina_em,status)
 VALUES(renovacao,aluno,grupo,periodo,((dia+2)+time '01:00') AT TIME ZONE 'America/Sao_Paulo',
        ((dia+4)+time '01:00') AT TIME ZONE 'America/Sao_Paulo','agendado');
 IF EXISTS (SELECT 1 FROM magika_private.projetar_marcos_notificacao(dia,referencia) p WHERE p.marco_id=marco) OR NOT EXISTS (
 SELECT 1 FROM magika_private.projetar_marcos_notificacao(dia+2,referencia) p
 WHERE p.ancora_id=periodo AND p.periodo_final_id=renovacao AND p.marco_id=marco) THEN RAISE EXCEPTION 'Renovação não recalculada'; END IF;
 UPDATE public.periodos_acesso SET status='cancelado' WHERE id=renovacao;
 IF NOT EXISTS (SELECT 1 FROM magika_private.projetar_marcos_notificacao(dia,referencia) p
 WHERE p.marco_id=marco AND p.periodo_final_id=periodo) THEN RAISE EXCEPTION 'Renovação cancelada reprogramou acesso'; END IF;
 IF EXISTS (SELECT 1 FROM public.notificacoes WHERE aluno_id=aluno) THEN RAISE EXCEPTION 'Simulação escreveu na fila'; END IF;
 UPDATE magika_private.usuarios_perfis SET ativo=false WHERE usuario_id=ator;
 SET LOCAL ROLE authenticated;
 BEGIN
  PERFORM public.crm_marcos_notificacao_simular(dia);
  RAISE EXCEPTION 'Operador revogado simulou';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM public.crm_marcos_horarios_consultar();
  RAISE EXCEPTION 'Operador revogado consultou horários';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $teste$;
RESET ROLE;
ROLLBACK;
