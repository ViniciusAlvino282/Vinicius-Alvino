-- Fronteiras e autorização no candidato instalado sobre a composição integral.
BEGIN;
DO $teste$
DECLARE
  escopo uuid;
  execucao uuid := gen_random_uuid();
  admin uuid := gen_random_uuid();
  titular uuid := gen_random_uuid();
  outro uuid := gen_random_uuid();
  admin_crm uuid := gen_random_uuid();
  operador_crm uuid := gen_random_uuid();
  bot uuid := gen_random_uuid();
  sessao uuid := gen_random_uuid();
  inclusor uuid := gen_random_uuid();
  removedor uuid := gen_random_uuid();
  notificador uuid := gen_random_uuid();
  trabalhador uuid;
  curso uuid;
  turma uuid;
  grupo uuid;
  produto uuid;
  aluno uuid;
  matricula uuid;
  pagamento uuid;
  operacao uuid;
  acao text;
  teto integer;
  tentativa integer;
  seq integer := 0;
  modo text;
  falha text;
  chamada text;
  obtido integer;
  esperado integer;
  persistido public.operacoes_grupo_whatsapp%rowtype;
  antes jsonb;
  depois jsonb;
  identidade_crm uuid;
  lista text;
  resposta jsonb;
  notificacao uuid;
  lease_notificacao uuid;
BEGIN
  IF current_database() !~ '^magika_adaptador_[a-f0-9]{8}$'
    OR EXISTS (SELECT 1 FROM pg_constraint WHERE conname='integracao_bloqueada') THEN
    RAISE EXCEPTION 'Teste exige clone de composição';
  END IF;
  INSERT INTO auth.users(id) VALUES(admin),(titular),(outro),(admin_crm),(operador_crm);
  INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo)
    VALUES(admin_crm,'administrador',true),(operador_crm,'operador',true);
  INSERT INTO integracao_privada.identidades(usuario_id,papel) VALUES(admin,'administrador'),(titular,'executor');
  INSERT INTO integracao_privada.execucoes(id,nome,status,criada_por) VALUES(execucao,'Fixture limites','ativa',admin);
  SET LOCAL ROLE magika_integracao;
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',admin)::text,true);
  PERFORM public.autorizar_executor_integracao(execucao,titular,clock_timestamp()+interval '1 hour');
  RESET ROLE;
  INSERT INTO public.bots(id,nome,telefone,ativo,habilitado_operacao) VALUES(bot,'Fixture composição','+5581999900940',true,true);
  INSERT INTO public.configuracoes_bot(bot_id,limite_tentativas) VALUES(bot,3)
    ON CONFLICT(bot_id) DO UPDATE SET limite_tentativas=excluded.limite_tentativas;
  INSERT INTO public.sessoes_bot(id,bot_id,estado,conectado_em) VALUES(sessao,bot,'conectado',now());
  INSERT INTO magika_private.vinculos_workers_operacionais(worker_id,sessao_id,usuario_id,finalidade,valido_ate)
    VALUES(inclusor,sessao,titular,'inclusao',now()+interval '1 hour'),(removedor,sessao,titular,'remocao',now()+interval '1 hour'),
      (notificador,sessao,titular,'notificacao',now()+interval '1 hour');

  FOREACH escopo IN ARRAY ARRAY[NULL::uuid,execucao] LOOP
    INSERT INTO public.cursos(nome,formato,execucao_integracao_id) VALUES('Fixture limites','turma',escopo) RETURNING id INTO curso;
    INSERT INTO public.turmas(curso_id,nome,status,inicio_em,data_inicio,execucao_integracao_id)
      VALUES(curso,'Fixture limites','ativa',now()-interval '1 day',current_date-1,escopo) RETURNING id INTO turma;
    INSERT INTO public.grupos_whatsapp(nome,whatsapp_group_id,ativo,autorizado,disponivel_no_whatsapp,modo_operacao,execucao_integracao_id)
      VALUES('Fixture limites',CASE WHEN escopo IS NULL THEN '120363790900000010@g.us' ELSE 'mg-int-'||gen_random_uuid()::text||'@g.us' END,
        true,true,true,'operacao_controlada',escopo) RETURNING id INTO grupo;
    INSERT INTO public.turmas_grupos_whatsapp(turma_id,grupo_whatsapp_id,ativo,execucao_integracao_id) VALUES(turma,grupo,true,escopo);
    INSERT INTO public.produtos(curso_id,turma_id,nome,tipo,duracao_dias,execucao_integracao_id)
      VALUES(curso,turma,'Fixture limites','matricula_turma',30,escopo) RETURNING id INTO produto;

    FOREACH teto IN ARRAY ARRAY[1,3,10] LOOP
      UPDATE public.configuracoes_bot SET limite_tentativas=CASE WHEN escopo IS NULL THEN teto ELSE 11-teto END WHERE bot_id=bot;
      UPDATE integracao_privada.execucoes SET limite_tentativas_participacao=teto WHERE id=escopo;
      FOREACH acao IN ARRAY ARRAY['adicionar','remover'] LOOP
        trabalhador:=CASE WHEN acao='adicionar' THEN inclusor ELSE removedor END;
        FOR tentativa IN teto-1..teto+1 LOOP
          seq:=seq+1;
          INSERT INTO public.alunos(nome,telefone,execucao_integracao_id)
            VALUES('Fixture limites','+558199993'||lpad(seq::text,4,'0'),escopo) RETURNING id INTO aluno;
          IF acao='adicionar' THEN
            INSERT INTO public.matriculas(aluno_id,curso_id,turma_id,produto_id,status,execucao_integracao_id)
              VALUES(aluno,curso,turma,produto,'solicitada',escopo) RETURNING id INTO matricula;
            INSERT INTO public.pagamentos(aluno_id,matricula_id,produto_id,valor,status,execucao_integracao_id)
              VALUES(aluno,matricula,produto,1,'aprovado',escopo) RETURNING id INTO pagamento;
            SELECT o.id INTO STRICT operacao FROM public.operacoes_grupo_whatsapp o WHERE o.pagamento_id=pagamento AND o.acao='adicionar';
          ELSE
            INSERT INTO public.participacoes_grupo(aluno_id,grupo_id,status,execucao_integracao_id)
              VALUES(aluno,grupo,'remocao_pendente',escopo);
            INSERT INTO public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,status,execucao_integracao_id)
              VALUES(aluno,grupo,acao,'pendente',escopo) RETURNING id INTO operacao;
          END IF;
          UPDATE public.operacoes_grupo_whatsapp SET tentativas=tentativa,status='falha',agendada_para=now()-interval '1 hour' WHERE id=operacao;

          FOREACH modo IN ARRAY CASE WHEN escopo IS NULL THEN ARRAY['especifica','lote'] ELSE ARRAY['simulada'] END LOOP
            chamada:=CASE modo
              WHEN 'lote' THEN CASE WHEN acao='adicionar' THEN 'public.reivindicar_operacoes_grupo_whatsapp($1,50,180)' ELSE 'public.reivindicar_remocoes_grupo_whatsapp($1,50,180)' END
              WHEN 'especifica' THEN CASE WHEN acao='adicionar' THEN 'public.reivindicar_inclusao_especifica_grupo_whatsapp($1,$2,180)' ELSE 'public.reivindicar_remocao_especifica_grupo_whatsapp($1,$2,180)' END
              ELSE CASE WHEN acao='adicionar' THEN 'public.reivindicar_inclusao_integracao($3,$1,$2,180)' ELSE 'public.reivindicar_remocao_integracao($3,$1,$2,180)' END END;

            IF tentativa=teto-1 AND teto=3 THEN
              SELECT to_jsonb(o) INTO antes FROM public.operacoes_grupo_whatsapp o WHERE o.id=operacao;
              FOREACH falha IN ARRAY CASE WHEN escopo IS NULL THEN ARRAY['ausente','outro','expirado','revogado'] ELSE ARRAY['ausente','outro'] END LOOP
                BEGIN
                  IF falha='expirado' THEN UPDATE magika_private.vinculos_workers_operacionais SET valido_ate=now()-interval '1 second' WHERE worker_id=trabalhador; END IF;
                  IF falha='revogado' THEN UPDATE magika_private.vinculos_workers_operacionais SET revogado_em=now() WHERE worker_id=trabalhador; END IF;
                  IF escopo IS NULL THEN SET LOCAL ROLE postgres; ELSE SET LOCAL ROLE magika_integracao; END IF;
                  PERFORM set_config('request.jwt.claims',CASE falha WHEN 'ausente' THEN '{}' WHEN 'outro' THEN jsonb_build_object('sub',outro)::text ELSE jsonb_build_object('sub',titular)::text END,true);
                  EXECUTE 'SELECT count(*) FROM '||chamada USING trabalhador,operacao,escopo;
                  RAISE EXCEPTION 'Identidade recusada era obrigatória em % (%)',modo,falha;
                EXCEPTION WHEN insufficient_privilege THEN NULL;
                END;
              END LOOP;
              SELECT to_jsonb(o) INTO depois FROM public.operacoes_grupo_whatsapp o WHERE o.id=operacao;
              IF antes IS DISTINCT FROM depois THEN RAISE EXCEPTION 'Negativas mudaram a operação'; END IF;
            END IF;

            PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',titular)::text,true);
            IF escopo IS NULL THEN SET LOCAL ROLE postgres; ELSE SET LOCAL ROLE magika_integracao; END IF;
            IF escopo IS NULL AND modo='especifica' THEN
              SET LOCAL ROLE authenticated;
              SELECT count(*) INTO obtido FROM jsonb_array_elements(public.executar_rpc_worker_operacional(
                CASE acao WHEN 'adicionar' THEN 'reivindicar_inclusao_especifica_grupo_whatsapp'
                  ELSE 'reivindicar_remocao_especifica_grupo_whatsapp' END,
                jsonb_build_object('p_operacao_id',operacao,'p_lease_segundos',240),trabalhador)) r
              WHERE r->>'operacao_id'=operacao::text;
            ELSE
              EXECUTE 'SELECT count(*) FROM '||chamada||' r WHERE r.operacao_id=$2' INTO obtido USING trabalhador,operacao,escopo;
            END IF;
            RESET ROLE;
            esperado:=CASE WHEN tentativa=teto-1 THEN 1 ELSE 0 END;
            IF obtido<>esperado THEN RAISE EXCEPTION 'Fronteira divergente (% %, limite %, tentativas %)',modo,acao,teto,tentativa; END IF;
            SELECT o.* INTO STRICT persistido FROM public.operacoes_grupo_whatsapp o WHERE o.id=operacao;
            IF persistido.tentativas<>tentativa+esperado
              OR persistido.status<>(CASE WHEN esperado=1 THEN 'processando' ELSE 'falha' END)
              OR persistido.worker_id IS DISTINCT FROM (CASE WHEN esperado=1 THEN trabalhador ELSE NULL END)
              OR persistido.executor_integracao_lease_id IS DISTINCT FROM (CASE WHEN esperado=1 AND escopo IS NOT NULL THEN titular ELSE NULL END)
              OR (persistido.lease_token IS NOT NULL)<>(esperado=1) THEN
              RAISE EXCEPTION 'Estado divergente após reivindicação';
            END IF;
            IF escopo IS NULL AND esperado=1 THEN
              SET LOCAL ROLE authenticated;
              resposta:=public.consultar_operacao_participacao_worker(operacao,trabalhador,persistido.lease_token,
                CASE acao WHEN 'adicionar' THEN 'inclusao' ELSE 'remocao' END);
              IF resposta IS NULL OR NOT (resposta ? 'grupo_jid') OR resposta ? 'lease_token'
                OR resposta ? 'aluno_id' OR (resposta ? 'telefone') IS DISTINCT FROM (acao='adicionar') THEN
                RAISE EXCEPTION 'Projecao da participacao incorreta';
              END IF;
              IF public.consultar_operacao_participacao_worker(operacao,trabalhador,gen_random_uuid(),
                CASE acao WHEN 'adicionar' THEN 'inclusao' ELSE 'remocao' END) IS NOT NULL THEN
                RAISE EXCEPTION 'Lease invalido retornou projecao';
              END IF;
              RESET ROLE;
            END IF;

            -- Reutilizar a mesma fixture nas duas entradas operacionais.
            IF modo='especifica' AND esperado=1 THEN
              UPDATE public.operacoes_grupo_whatsapp SET status='falha',tentativas=tentativa,worker_id=NULL,lease_token=NULL,lease_expires_at=NULL WHERE id=operacao;
            END IF;
          END LOOP;
          IF teto=3 AND tentativa=teto AND acao='remover' THEN
            IF escopo IS NOT NULL THEN UPDATE public.configuracoes_bot SET limite_tentativas=1 WHERE bot_id=bot; END IF;
            FOREACH lista IN ARRAY ARRAY['operacoes','indeterminadas','falhas_definitivas'] LOOP
              UPDATE public.operacoes_grupo_whatsapp SET
                status=CASE lista WHEN 'indeterminadas' THEN 'indeterminada' WHEN 'falhas_definitivas' THEN 'cancelada' ELSE 'falha' END,
                ultimo_erro=CASE WHEN lista='falhas_definitivas' THEN 'validade_contratual_vencida' ELSE 'fixture sem conteúdo público' END
              WHERE id=operacao;
              FOREACH identidade_crm IN ARRAY ARRAY[admin_crm,operador_crm] LOOP
                SET LOCAL ROLE authenticated;
                PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',identidade_crm)::text,true);
                resposta:=public.crm_listar_tentativas_esgotadas(100);
                RESET ROLE;
                IF (EXISTS(SELECT 1 FROM jsonb_array_elements(resposta->lista) r WHERE r->>'operacao_id'=operacao::text)) IS DISTINCT FROM (escopo IS NULL)
                  OR resposta::text LIKE '%fixture sem conteúdo público%'
                  OR resposta::text LIKE '%lease_token%'
                  OR resposta::text LIKE '%worker_id%' THEN
                  RAISE EXCEPTION 'Listagem CRM divergiu do contrato de escopo ou projeção';
                END IF;
              END LOOP;
            END LOOP;
          END IF;
          UPDATE public.operacoes_grupo_whatsapp SET status='cancelada',worker_id=NULL,lease_token=NULL,lease_expires_at=NULL WHERE id=operacao;
        END LOOP;
      END LOOP;
    END LOOP;
  END LOOP;

  UPDATE public.configuracoes_bot SET limite_tentativas=3 WHERE bot_id=bot;
  INSERT INTO public.alunos(nome,telefone) VALUES('Fixture notificações','+5581999900947') RETURNING id INTO aluno;
  FOR tentativa IN 4..6 LOOP
    INSERT INTO public.notificacoes(aluno_id,tipo,canal,status,chave_evento,mensagem,tentativas,agendada_para)
      VALUES(aluno,'mensagem_manual','whatsapp','falha',gen_random_uuid()::text,'Fixture',tentativa,now()-interval '1 hour')
      RETURNING id INTO notificacao;
    PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',titular)::text,true);
    SET LOCAL ROLE authenticated;
    SELECT n.lease_token INTO lease_notificacao FROM public.reivindicar_notificacoes(100,notificador,600) n WHERE n.notificacao_id=notificacao;
    RESET ROLE;
    IF (lease_notificacao IS NOT NULL) IS DISTINCT FROM (tentativa=4) THEN RAISE EXCEPTION 'Teto próprio de notificações foi alterado'; END IF;
    IF tentativa=4 THEN
      BEGIN
        UPDATE magika_private.vinculos_workers_operacionais SET revogado_em=now() WHERE worker_id=notificador;
        SET LOCAL ROLE authenticated;
        PERFORM public.iniciar_envio_notificacao(notificacao,notificador,lease_notificacao);
        RAISE EXCEPTION 'Vínculo revogado iniciou envio';
      EXCEPTION WHEN insufficient_privilege THEN NULL;
      END;
      IF (SELECT envio_iniciado_em FROM public.notificacoes WHERE id=notificacao) IS NOT NULL THEN RAISE EXCEPTION 'Recusa de notificação alterou a fila'; END IF;
      SET LOCAL ROLE authenticated;
      IF public.iniciar_envio_notificacao(notificacao,notificador,lease_notificacao) IS DISTINCT FROM true THEN RAISE EXCEPTION 'Notificador vinculado recusado'; END IF;
      PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',gen_random_uuid())::text,true);
      BEGIN
        PERFORM public.marcar_notificacao_enviada(notificacao,'fixture',notificador,lease_notificacao);
        RAISE EXCEPTION 'Outro usuario finalizou notificacao';
      EXCEPTION WHEN insufficient_privilege THEN NULL;
      END;
      PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',titular)::text,true);
      IF public.marcar_notificacao_enviada(notificacao,'fixture',notificador,gen_random_uuid()) IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Lease incorreto finalizou notificacao';
      END IF;
      IF public.marcar_notificacao_enviada(notificacao,'fixture',notificador,lease_notificacao) IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Titular nao finalizou notificacao';
      END IF;
      RESET ROLE;
    END IF;
    IF (SELECT n.tentativas FROM public.notificacoes n WHERE n.id=notificacao)<>greatest(5,tentativa) THEN
      RAISE EXCEPTION 'Contador da fila de notificações divergente';
    END IF;
  END LOOP;
END $teste$;
ROLLBACK;
