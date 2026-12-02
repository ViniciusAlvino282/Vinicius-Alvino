BEGIN;
DO $teste$
DECLARE
  simulado boolean;
  escopo uuid;
  execucao uuid:=gen_random_uuid();
  gestor uuid:=gen_random_uuid();
  ator uuid:=gen_random_uuid();
  worker uuid:=gen_random_uuid();
  bot_real uuid:=gen_random_uuid();
  bot_simulado uuid:=current_setting('magika.fixture_criacao_bot')::uuid;
  sessao uuid:=gen_random_uuid();
  curso uuid; turma uuid; aluno uuid; produto uuid; matricula uuid; pagamento uuid;
  operacao uuid; token uuid; titular uuid; conta text:='491760000000@s.whatsapp.net';
  limite integer; historico integer; sequencia integer:=0;
  reserva jsonb;
  reservado text;
  chamada text;
  referencia text;
  marcado boolean;
  total bigint;
BEGIN
  IF current_database() !~ '^magika_adaptador_[a-f0-9]{8}$' THEN RAISE EXCEPTION 'Clone obrigatório'; END IF;
  INSERT INTO auth.users(id) VALUES(gestor),(ator);
  INSERT INTO integracao_privada.identidades(usuario_id,papel) VALUES(gestor,'administrador'),(ator,'executor');
  INSERT INTO integracao_privada.execucoes(id,nome,status,criada_por,bot_criacao_id)
    VALUES(execucao,'Fixture limites criação','ativa',gestor,bot_simulado);
  INSERT INTO integracao_privada.autorizacoes(execucao_id,usuario_id,autorizada_por,valida_ate)
    VALUES(execucao,ator,gestor,clock_timestamp()+interval '1 hour');
  INSERT INTO public.bots(id,nome,telefone,ativo,habilitado_operacao)
    VALUES(bot_real,'Bot real sintético','+5581999900946',true,true);
  INSERT INTO public.configuracoes_bot(bot_id,limite_tentativas) VALUES(bot_real,3)
    ON CONFLICT(bot_id) DO UPDATE SET limite_tentativas=excluded.limite_tentativas;
  INSERT INTO public.sessoes_bot(id,bot_id,estado,conectado_em) VALUES(sessao,bot_real,'conectado',now());
  INSERT INTO magika_private.vinculos_workers_operacionais(worker_id,sessao_id,usuario_id,finalidade,valido_ate)
    VALUES(worker,sessao,ator,'criacao',now()+interval '1 hour');
  FOREACH simulado IN ARRAY ARRAY[false,true] LOOP
    escopo:=CASE WHEN simulado THEN execucao END;
    INSERT INTO public.cursos(nome,formato,execucao_integracao_id) VALUES('Fixture criação','turma',escopo) RETURNING id INTO curso;
    FOREACH limite IN ARRAY ARRAY[1,3,10] LOOP
      UPDATE public.configuracoes_bot SET limite_tentativas=limite WHERE bot_id=(CASE WHEN simulado THEN bot_simulado ELSE bot_real END);
      FOR historico IN limite-1..limite+1 LOOP
        sequencia:=sequencia+1;
        INSERT INTO public.turmas(curso_id,nome,status,inicio_em,data_inicio,execucao_integracao_id)
          VALUES(curso,'Fixture criação '||sequencia,'ativa',now()-interval '1 day',current_date-1,escopo) RETURNING id INTO turma;
        INSERT INTO public.alunos(nome,telefone,execucao_integracao_id)
          VALUES('Fixture criação','+558199994'||lpad(sequencia::text,4,'0'),escopo) RETURNING id INTO aluno;
        INSERT INTO public.produtos(curso_id,turma_id,nome,tipo,duracao_dias,execucao_integracao_id)
          VALUES(curso,turma,'Fixture criação','matricula_turma',30,escopo) RETURNING id INTO produto;
        INSERT INTO public.matriculas(aluno_id,curso_id,turma_id,produto_id,status,execucao_integracao_id)
          VALUES(aluno,curso,turma,produto,'solicitada',escopo) RETURNING id INTO matricula;
        INSERT INTO public.pagamentos(aluno_id,matricula_id,produto_id,valor,status,execucao_integracao_id)
          VALUES(aluno,matricula,produto,1,'aprovado',escopo) RETURNING id INTO pagamento;
        -- O marcador pode ter sido limpo após prova de ausência. O contador permanece.
        IF historico>0 THEN
          INSERT INTO public.operacoes_criacao_grupo_whatsapp(turma_id,nome_grupo,primeiro_aluno_id,primeira_matricula_id,
            primeiro_pagamento_id,status,tentativas_externas,execucao_integracao_id,created_at)
            VALUES(turma,'Fixture criação',aluno,matricula,pagamento,'falha',historico,escopo,now()-interval '1 day');
        END IF;
        PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',ator)::text,true);
        IF simulado THEN
          SET LOCAL ROLE magika_integracao;
          SELECT to_jsonb(r) INTO STRICT reserva FROM public.reservar_criacao_grupo_whatsapp_integracao(execucao,turma,worker,240) r;
        ELSE
          SET LOCAL ROLE authenticated;
          reserva:=public.executar_rpc_worker_operacional('reservar_criacao_grupo_whatsapp',
            jsonb_build_object('p_turma_id',turma,'p_lease_segundos',240),worker)->0;
        END IF;
        RESET ROLE;
        reservado:=reserva->>'status';
        IF reservado IS DISTINCT FROM (CASE WHEN historico=limite-1 THEN 'reserva_adquirida' ELSE 'tentativas_esgotadas' END) THEN
          RAISE EXCEPTION 'Fronteira de reserva divergente no limite %, histórico %, simulação %: %',limite,historico,simulado,reservado;
        END IF;
        SELECT coalesce(sum(o.tentativas_externas),0) INTO total FROM public.operacoes_criacao_grupo_whatsapp o WHERE o.turma_id=turma;
        IF total<>historico THEN RAISE EXCEPTION 'Reserva consumiu tentativa'; END IF;
        IF historico>=limite THEN CONTINUE; END IF;

        operacao:=(reserva->>'operacao_id')::uuid; token:=(reserva->>'lease_token')::uuid;
        IF limite=3 THEN
          UPDATE public.operacoes_criacao_grupo_whatsapp SET lease_expires_at=clock_timestamp()-interval '1 second' WHERE id=operacao;
          IF simulado THEN
            SET LOCAL ROLE magika_integracao;
            marcado:=public.marcar_inicio_criacao_grupo_whatsapp_integracao(execucao,operacao,worker,token);
            SELECT r.status INTO STRICT reservado FROM public.reservar_criacao_grupo_whatsapp_integracao(execucao,turma,worker,240) r;
          ELSE
            SET LOCAL ROLE postgres;
            marcado:=public.marcar_inicio_criacao_grupo_whatsapp(operacao,worker,token);
            SELECT r.status INTO STRICT reservado FROM public.reservar_criacao_grupo_whatsapp(turma,worker,240) r;
          END IF;
          RESET ROLE;
          IF marcado IS DISTINCT FROM false OR reservado IS DISTINCT FROM 'aguardando_reagendamento'
            OR (SELECT o.tentativas_externas FROM public.operacoes_criacao_grupo_whatsapp o WHERE o.id=operacao)<>0 THEN
            RAISE EXCEPTION 'Lease expirado antes do início alterou o contador ou ignorou o reagendamento';
          END IF;
          UPDATE public.operacoes_criacao_grupo_whatsapp SET updated_at=clock_timestamp()-interval '2 minutes' WHERE id=operacao;
          IF simulado THEN
            SET LOCAL ROLE magika_integracao;
            SELECT to_jsonb(r) INTO STRICT reserva FROM public.reservar_criacao_grupo_whatsapp_integracao(execucao,turma,worker,240) r;
          ELSE
            SET LOCAL ROLE authenticated;
          reserva:=public.executar_rpc_worker_operacional('reservar_criacao_grupo_whatsapp',
            jsonb_build_object('p_turma_id',turma,'p_lease_segundos',240),worker)->0;
          END IF;
          RESET ROLE;
          IF reserva->>'status' IS DISTINCT FROM 'reserva_adquirida' THEN RAISE EXCEPTION 'Nova reserva após reagendamento não foi liberada'; END IF;
          operacao:=(reserva->>'operacao_id')::uuid; token:=(reserva->>'lease_token')::uuid;
        END IF;
        IF simulado THEN
          referencia:='7K4M9X2P8D6R3N'||lpad(sequencia::text,2,'0');
          SET LOCAL ROLE magika_integracao;
          chamada:=public.preparar_correlacao_criacao_whatsapp_integracao(execucao,operacao,worker,token,
            referencia,'Fixture [MG-'||referencia||']',conta,'INTEGRACAO');
          RESET ROLE;
          IF chamada IS DISTINCT FROM 'preparado' THEN RAISE EXCEPTION 'Preparação da correlação falhou'; END IF;
        END IF;
        IF NOT simulado THEN
          SET LOCAL ROLE authenticated;
          IF public.consultar_grupo_turma_worker(turma,worker) IS NOT NULL THEN
            RAISE EXCEPTION 'Turma sem grupo apresentou vinculo';
          END IF;
          IF public.consultar_correlacao_criacao_worker(operacao,worker,token)
            IS DISTINCT FROM '{"referencia_criacao":null,"nome_enviado":null}'::jsonb THEN
            RAISE EXCEPTION 'Projecao de correlacao incorreta';
          END IF;
          IF public.consultar_correlacao_criacao_worker(operacao,worker,gen_random_uuid()) IS NOT NULL THEN
            RAISE EXCEPTION 'Lease incorreto retornou correlacao';
          END IF;
          RESET ROLE;
        END IF;

        IF NOT simulado THEN
          BEGIN
            INSERT INTO public.operacoes_criacao_grupo_whatsapp(turma_id,nome_grupo,primeiro_aluno_id,
              primeira_matricula_id,primeiro_pagamento_id,status,resultado)
            VALUES(turma,'Recibo ambiguo',aluno,matricula,pagamento,'falha',
              '{"reconciliacao":{"consulta_conclusiva":false}}');
            SET LOCAL ROLE postgres;
            IF public.marcar_inicio_criacao_grupo_whatsapp(operacao,worker,token) IS DISTINCT FROM false THEN
              RAISE EXCEPTION 'Historico indeterminado permitiu iniciar chamada';
            END IF;
            RESET ROLE;
            UPDATE public.operacoes_criacao_grupo_whatsapp SET status='falha',worker_id=NULL,lease_token=NULL,
              lease_expires_at=NULL WHERE id=operacao;
            SET LOCAL ROLE postgres;
            SELECT r.status INTO STRICT reservado FROM public.reservar_criacao_grupo_whatsapp(turma,worker,240) r;
            IF reservado IS DISTINCT FROM 'historico_indeterminado' THEN
              RAISE EXCEPTION 'Historico indeterminado nao bloqueou a reserva: %',reservado;
            END IF;
            RAISE EXCEPTION USING ERRCODE='P9012',MESSAGE='Reverter fixture de historico excepcional';
          EXCEPTION WHEN SQLSTATE 'P9012' THEN NULL;
          END;
        END IF;

        IF NOT simulado THEN
          IF NOT EXISTS (
            SELECT 1 FROM magika_private.titulares_operacionais h
            WHERE h.fila='criacao' AND h.operacao_id=operacao AND h.usuario_id=ator
              AND h.lease_token=token
          ) THEN
            RAISE EXCEPTION 'Reserva dedicada sem titular persistido';
          END IF;
          BEGIN
            UPDATE magika_private.vinculos_workers_operacionais SET revogado_em=now() WHERE worker_id=worker;
            SET LOCAL ROLE authenticated;
            PERFORM public.executar_rpc_worker_operacional('marcar_inicio_criacao_grupo_whatsapp',
              jsonb_build_object('p_operacao_id',operacao,'p_lease_token',token),worker);
            RAISE EXCEPTION 'Inicio dedicado aceitou vinculo revogado';
          EXCEPTION WHEN insufficient_privilege THEN NULL;
          END;
        END IF;

        -- A fixture de fronteira testa a negação dentro da vigência e a repetição após sucesso.
        IF simulado THEN
          SET LOCAL ROLE magika_integracao;
          IF public.marcar_inicio_criacao_grupo_whatsapp_integracao(execucao,operacao,worker,gen_random_uuid()) IS DISTINCT FROM false THEN RAISE EXCEPTION 'Lease simulado incorreto iniciou'; END IF;
          IF public.marcar_inicio_criacao_grupo_whatsapp_integracao(execucao,operacao,worker,token) IS DISTINCT FROM true THEN RAISE EXCEPTION 'Início simulado legítimo recusado'; END IF;
          marcado:=public.marcar_inicio_criacao_grupo_whatsapp_integracao(execucao,operacao,worker,token);
        ELSE
          SET LOCAL ROLE authenticated;
          BEGIN
            PERFORM public.executar_rpc_worker_operacional('marcar_inicio_criacao_grupo_whatsapp',
              jsonb_build_object('p_operacao_id',operacao,'p_lease_token',gen_random_uuid()),worker);
            RAISE EXCEPTION 'Lease operacional incorreto iniciou';
          EXCEPTION WHEN insufficient_privilege THEN NULL;
          END;
          IF public.executar_rpc_worker_operacional('marcar_inicio_criacao_grupo_whatsapp',
            jsonb_build_object('p_operacao_id',operacao,'p_lease_token',token),worker) IS DISTINCT FROM 'true'::jsonb THEN
            RAISE EXCEPTION 'Inicio operacional legitimo recusado';
          END IF;
          marcado:=(public.executar_rpc_worker_operacional('marcar_inicio_criacao_grupo_whatsapp',
            jsonb_build_object('p_operacao_id',operacao,'p_lease_token',token),worker))::boolean;
        END IF;
        RESET ROLE;
        IF marcado IS DISTINCT FROM false THEN RAISE EXCEPTION 'Início repetido aceito'; END IF;
        SELECT sum(o.tentativas_externas) INTO total FROM public.operacoes_criacao_grupo_whatsapp o WHERE o.turma_id=turma;
        IF total<>limite THEN RAISE EXCEPTION 'Marcador não contabilizou exatamente uma tentativa'; END IF;

        UPDATE public.operacoes_criacao_grupo_whatsapp SET lease_expires_at=clock_timestamp()-interval '1 second' WHERE id=operacao;
        IF simulado THEN
          SET LOCAL ROLE magika_integracao;
          SELECT r.status INTO STRICT reservado FROM public.reservar_criacao_grupo_whatsapp_integracao(execucao,turma,worker,240) r;
        ELSE
          SET LOCAL ROLE postgres;
          SELECT r.status INTO STRICT reservado FROM public.reservar_criacao_grupo_whatsapp(turma,worker,240) r;
        END IF;
        RESET ROLE;
        IF reservado IS DISTINCT FROM 'indeterminada' THEN RAISE EXCEPTION 'Lease após início perdeu a reconciliação'; END IF;
        SELECT executor_integracao_lease_id INTO titular FROM public.operacoes_criacao_grupo_whatsapp WHERE id=operacao;
        IF titular IS DISTINCT FROM (CASE WHEN simulado THEN ator END) THEN RAISE EXCEPTION 'Vínculo da reconciliação perdido'; END IF;
        IF NOT simulado THEN
          BEGIN
            UPDATE magika_private.vinculos_workers_operacionais SET revogado_em=now() WHERE worker_id=worker;
            SET LOCAL ROLE authenticated;
            IF public.consultar_recuperacao_criacao_worker(operacao,worker)->'operacao'->>'status' IS DISTINCT FROM 'indeterminada' THEN
              RAISE EXCEPTION 'Titular revogado perdeu a leitura da prova';
            END IF;
            PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',gen_random_uuid())::text,true);
            BEGIN
              PERFORM public.consultar_recuperacao_criacao_worker(operacao,worker);
              RAISE EXCEPTION 'Outro usuario leu prova da operacao';
            EXCEPTION WHEN insufficient_privilege THEN NULL;
            END;
            RAISE EXCEPTION USING ERRCODE='P9013',MESSAGE='Reverter revogacao da fixture';
          EXCEPTION WHEN SQLSTATE 'P9013' THEN NULL;
          END;
        END IF;

        IF NOT simulado THEN
          SET LOCAL ROLE postgres;
          BEGIN
            PERFORM public.reconciliar_criacao_grupo_whatsapp(operacao,false,NULL,'{"consulta_conclusiva":true,"grupo_encontrado":true}');
            RAISE EXCEPTION USING ERRCODE='P9011',MESSAGE='Evidência contraditória aceita';
          EXCEPTION WHEN raise_exception THEN NULL;
          END;
          chamada:=public.reconciliar_criacao_grupo_whatsapp(operacao,false,NULL,'{"consulta_conclusiva":true,"grupo_encontrado":false}');
          SELECT r.status INTO STRICT reservado FROM public.reservar_criacao_grupo_whatsapp(turma,worker,240) r;
          RESET ROLE;
          IF chamada IS DISTINCT FROM 'falha_reconciliada_sem_grupo' OR reservado IS DISTINCT FROM 'tentativas_esgotadas'
            OR NOT EXISTS(SELECT 1 FROM public.operacoes_criacao_grupo_whatsapp o WHERE o.id=operacao
              AND o.tentativas_externas=1 AND o.chamada_externa_iniciada_em IS NULL AND o.status='falha') THEN
            RAISE EXCEPTION 'Prova negativa liberou nova mutação esgotada ou alterou o contador';
          END IF;
        END IF;
      END LOOP;
    END LOOP;
  END LOOP;
END $teste$;
ROLLBACK;
