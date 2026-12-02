-- Candidate operacional dedicado. Exclusivo do laboratorio enquanto H1 estiver bloqueada.
BEGIN;
DO $$ BEGIN IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' OR session_user <> 'postgres' THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $$;

CREATE TABLE magika_private.titulares_operacionais (
  fila text NOT NULL CHECK (fila IN ('participacao','criacao')),
  operacao_id uuid NOT NULL,
  worker_id uuid NOT NULL,
  usuario_id uuid NOT NULL,
  lease_token uuid NOT NULL,
  PRIMARY KEY (fila,operacao_id)
);
ALTER TABLE magika_private.titulares_operacionais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON magika_private.titulares_operacionais FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.executar_rpc_worker_operacional(p_rpc text,p_dados jsonb,p_worker_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  w uuid:=p_worker_id;
  o uuid:=(p_dados->>'p_operacao_id')::uuid;
  l uuid:=(p_dados->>'p_lease_token')::uuid;
  ator uuid:=auth.uid();
  finalidade text;
  acao_operacao text;
  fase text;
  v_fila text;
  iniciada boolean;
  resposta jsonb;
  reserva jsonb;
  turma_reconciliada uuid;
  lease_reconciliado uuid;
  evidencia jsonb;
  jid_reconciliado text;
BEGIN
  IF ator IS NULL OR w IS NULL OR jsonb_typeof(p_dados) IS DISTINCT FROM 'object'
    OR (p_dados ? 'p_worker_id' AND (p_dados->>'p_worker_id')::uuid IS DISTINCT FROM w) THEN
    RAISE EXCEPTION 'Identidade operacional indisponivel' USING ERRCODE='42501';
  END IF;
  CASE p_rpc
    WHEN 'reivindicar_inclusao_especifica_grupo_whatsapp' THEN finalidade:='inclusao'; fase:='claim';
    WHEN 'reivindicar_remocao_especifica_grupo_whatsapp' THEN finalidade:='remocao'; fase:='claim';
    WHEN 'proxima_compensacao_whatsapp' THEN finalidade:='inclusao'; fase:='active';
    WHEN 'validar_primeira_concessao_antes_mutacao_whatsapp' THEN finalidade:='inclusao'; fase:='active';
    WHEN 'validar_renovacao_antes_mutacao_whatsapp' THEN finalidade:='inclusao'; fase:='active';
    WHEN 'transicionar_mutacao_whatsapp' THEN finalidade:='participacao'; fase:='transition';
    WHEN 'finalizar_operacao_grupo_whatsapp' THEN finalidade:='participacao'; fase:='finish';
    WHEN 'confirmar_inclusao_grupo_whatsapp' THEN finalidade:='inclusao'; fase:='late';
    WHEN 'confirmar_remocao_grupo_whatsapp' THEN finalidade:='remocao'; fase:='late';
    WHEN 'reconciliar_remocao_grupo_whatsapp' THEN finalidade:='remocao'; fase:='recovery';
    WHEN 'reservar_criacao_grupo_whatsapp' THEN finalidade:='criacao'; fase:='claim';
    WHEN 'reservar_criacao_grupo_whatsapp_multipla' THEN finalidade:='criacao'; fase:='claim';
    WHEN 'validar_primeiro_aluno_criacao_grupo_whatsapp' THEN finalidade:='criacao'; fase:='active';
    WHEN 'preparar_correlacao_criacao_whatsapp' THEN finalidade:='criacao'; fase:='active';
    WHEN 'marcar_inicio_criacao_grupo_whatsapp' THEN finalidade:='criacao'; fase:='active';
    WHEN 'registrar_grupo_criado_whatsapp' THEN finalidade:='criacao'; fase:='late';
    WHEN 'confirmar_criacao_grupo_whatsapp' THEN finalidade:='criacao'; fase:='late';
    WHEN 'confirmar_criacao_grupo_whatsapp_multipla' THEN finalidade:='criacao'; fase:='late';
    WHEN 'marcar_falha_criacao_grupo_whatsapp' THEN finalidade:='criacao'; fase:='active';
    WHEN 'marcar_indeterminada_criacao_grupo_whatsapp' THEN finalidade:='criacao'; fase:='late';
    WHEN 'recuperar_jid_criacao_whatsapp' THEN finalidade:='criacao'; fase:='recovery';
    WHEN 'reconciliar_criacao_grupo_whatsapp' THEN finalidade:='criacao'; fase:='recovery';
    WHEN 'reconciliar_criacao_grupo_whatsapp_multipla' THEN finalidade:='criacao'; fase:='recovery';
    ELSE RAISE EXCEPTION 'RPC operacional indisponivel' USING ERRCODE='42501';
  END CASE;
  v_fila:=CASE WHEN finalidade='criacao' THEN 'criacao' ELSE 'participacao' END;
  IF v_fila='participacao' AND o IS NOT NULL THEN
    SELECT op.acao,op.mutacao_inicio_em IS NOT NULL INTO acao_operacao,iniciada
    FROM public.operacoes_grupo_whatsapp op WHERE op.id=o AND op.execucao_integracao_id IS NULL;
    IF finalidade='participacao' THEN
      finalidade:=CASE acao_operacao WHEN 'adicionar' THEN 'inclusao' WHEN 'remover' THEN 'remocao' END;
    ELSIF acao_operacao IS DISTINCT FROM (CASE finalidade WHEN 'inclusao' THEN 'adicionar' ELSE 'remover' END) THEN
      RAISE EXCEPTION 'Operacao indisponivel' USING ERRCODE='42501';
    END IF;
  ELSIF v_fila='criacao' AND o IS NOT NULL THEN
    SELECT op.chamada_externa_iniciada_em IS NOT NULL INTO iniciada
    FROM public.operacoes_criacao_grupo_whatsapp op WHERE op.id=o AND op.execucao_integracao_id IS NULL;
  END IF;
  IF fase='transition' THEN
    fase:=CASE WHEN p_dados->>'p_fase'='retorno' THEN 'late' ELSE 'active' END;
  ELSIF fase='finish' THEN
    IF iniciada AND (p_dados->>'p_status') IS DISTINCT FROM 'indeterminada' THEN
      RAISE EXCEPTION 'Resultado externo exige reconciliacao' USING ERRCODE='42501';
    END IF;
    fase:=CASE WHEN iniciada THEN 'late' ELSE 'active' END;
  END IF;
  IF fase NOT IN ('late','recovery') OR (fase='late' AND iniciada IS DISTINCT FROM true) THEN
    PERFORM magika_private.limite_worker_vinculado(w,finalidade);
  END IF;
  IF fase<>'claim' AND o IS NOT NULL THEN
    PERFORM 1 FROM magika_private.titulares_operacionais t
    WHERE t.fila=v_fila AND t.operacao_id=o
      AND t.worker_id=w AND t.usuario_id=ator AND (fase='recovery' OR t.lease_token=l);
    IF NOT FOUND OR (fase='recovery' AND iniciada IS DISTINCT FROM true) THEN
      RAISE EXCEPTION 'Titularidade operacional indisponivel' USING ERRCODE='42501';
    END IF;
  END IF;
  CASE p_rpc
    WHEN 'reivindicar_inclusao_especifica_grupo_whatsapp' THEN
      SELECT coalesce(jsonb_agg(to_jsonb(r)),'[]'::jsonb) INTO resposta
      FROM public.reivindicar_inclusao_especifica_grupo_whatsapp(w,o,coalesce((p_dados->>'p_lease_segundos')::integer,240)) r;
    WHEN 'reivindicar_remocao_especifica_grupo_whatsapp' THEN
      SELECT coalesce(jsonb_agg(to_jsonb(r)),'[]'::jsonb) INTO resposta
      FROM public.reivindicar_remocao_especifica_grupo_whatsapp(w,o,coalesce((p_dados->>'p_lease_segundos')::integer,180)) r;
    WHEN 'proxima_compensacao_whatsapp' THEN
      resposta:=to_jsonb(public.proxima_compensacao_whatsapp());
    WHEN 'validar_primeira_concessao_antes_mutacao_whatsapp' THEN
      resposta:=to_jsonb(public.validar_primeira_concessao_antes_mutacao_whatsapp(o,w,l,p_dados->>'p_jid'));
    WHEN 'validar_renovacao_antes_mutacao_whatsapp' THEN
      resposta:=to_jsonb(public.validar_renovacao_antes_mutacao_whatsapp(o,w,l));
    WHEN 'transicionar_mutacao_whatsapp' THEN
      resposta:=to_jsonb(public.transicionar_mutacao_whatsapp(o,w,l,p_dados->>'p_fase',p_dados->>'p_jid'));
    WHEN 'finalizar_operacao_grupo_whatsapp' THEN
      resposta:=to_jsonb(public.finalizar_operacao_grupo_whatsapp(o,w,l,p_dados->>'p_status',p_dados->>'p_erro',coalesce((p_dados->'p_resultado')::jsonb,'{}'::jsonb),coalesce((p_dados->>'p_reagendar_em_segundos')::integer,60)));
    WHEN 'confirmar_inclusao_grupo_whatsapp' THEN
      SELECT coalesce(jsonb_agg(to_jsonb(r)),'[]'::jsonb) INTO resposta
      FROM public.confirmar_inclusao_grupo_whatsapp(o,w,l,p_dados->>'p_id_externo',coalesce((p_dados->'p_resultado')::jsonb,'{}'::jsonb)) r;
    WHEN 'confirmar_remocao_grupo_whatsapp' THEN
      resposta:=to_jsonb(public.confirmar_remocao_grupo_whatsapp(o,w,l,p_dados->>'p_id_externo',coalesce((p_dados->'p_resultado')::jsonb,'{}'::jsonb)));
    WHEN 'reconciliar_remocao_grupo_whatsapp' THEN
      resposta:=to_jsonb(public.reconciliar_remocao_grupo_whatsapp(o,(p_dados->>'p_membro_encontrado')::boolean,coalesce((p_dados->'p_resultado_consulta')::jsonb,'{}'::jsonb),p_dados->>'p_observacao'));
    WHEN 'reservar_criacao_grupo_whatsapp' THEN
      SELECT coalesce(jsonb_agg(to_jsonb(r)),'[]'::jsonb) INTO resposta
      FROM public.reservar_criacao_grupo_whatsapp((p_dados->>'p_turma_id')::uuid,w,coalesce((p_dados->>'p_lease_segundos')::integer,240)) r;
    WHEN 'reservar_criacao_grupo_whatsapp_multipla' THEN
      resposta:=to_jsonb(public.reservar_criacao_grupo_whatsapp_multipla((p_dados->>'p_turma_id')::uuid,w,coalesce((p_dados->>'p_lease_segundos')::integer,240),(p_dados->>'p_max_participantes')::integer));
    WHEN 'validar_primeiro_aluno_criacao_grupo_whatsapp' THEN
      SELECT coalesce(jsonb_agg(to_jsonb(r)),'[]'::jsonb) INTO resposta
      FROM public.validar_primeiro_aluno_criacao_grupo_whatsapp(o,w,l) r;
    WHEN 'preparar_correlacao_criacao_whatsapp' THEN
      resposta:=to_jsonb(public.preparar_correlacao_criacao_whatsapp(o,w,l,p_dados->>'p_referencia',p_dados->>'p_nome',p_dados->>'p_conta',p_dados->>'p_ambiente'));
    WHEN 'marcar_inicio_criacao_grupo_whatsapp' THEN
      resposta:=to_jsonb(public.marcar_inicio_criacao_grupo_whatsapp(o,w,l));
    WHEN 'registrar_grupo_criado_whatsapp' THEN
      resposta:=to_jsonb(public.registrar_grupo_criado_whatsapp(o,w,l,p_dados->>'p_whatsapp_group_jid'));
    WHEN 'confirmar_criacao_grupo_whatsapp' THEN
      resposta:=to_jsonb(public.confirmar_criacao_grupo_whatsapp(o,w,l,coalesce((p_dados->'p_resultado')::jsonb,'{}'::jsonb)));
    WHEN 'confirmar_criacao_grupo_whatsapp_multipla' THEN
      resposta:=to_jsonb(public.confirmar_criacao_grupo_whatsapp_multipla(o,w,l,coalesce((p_dados->'p_resultado')::jsonb,'{}'::jsonb)));
    WHEN 'marcar_falha_criacao_grupo_whatsapp' THEN
      resposta:=to_jsonb(public.marcar_falha_criacao_grupo_whatsapp(o,w,l,p_dados->>'p_motivo'));
    WHEN 'marcar_indeterminada_criacao_grupo_whatsapp' THEN
      resposta:=to_jsonb(public.marcar_indeterminada_criacao_grupo_whatsapp(o,w,l,p_dados->>'p_motivo',p_dados->>'p_whatsapp_group_jid'));
    WHEN 'recuperar_jid_criacao_whatsapp' THEN
      resposta:=to_jsonb(public.recuperar_jid_criacao_whatsapp(o,w,p_dados->>'p_ambiente',(p_dados->'p_journal')::jsonb,(p_dados->'p_triagem')::jsonb));
    WHEN 'reconciliar_criacao_grupo_whatsapp' THEN
      resposta:=to_jsonb(public.reconciliar_criacao_grupo_whatsapp(o,(p_dados->>'p_grupo_encontrado')::boolean,p_dados->>'p_whatsapp_group_jid',coalesce((p_dados->'p_resultado')::jsonb,'{}'::jsonb)));
    WHEN 'reconciliar_criacao_grupo_whatsapp_multipla' THEN
      evidencia:=p_dados->'p_resultado';
      jid_reconciliado:=evidencia->>'grupo_jid';
      IF jid_reconciliado IS NULL OR jid_reconciliado !~ '^[A-Za-z0-9_.-]+@g[.]us$'
        OR evidencia->'consulta_conclusiva' IS DISTINCT FROM 'true'::jsonb
        OR evidencia->'grupo_encontrado' IS DISTINCT FROM 'true'::jsonb THEN
        RAISE EXCEPTION 'Reconciliacao multipla exige identificacao conclusiva do grupo.';
      END IF;
      SELECT op.turma_id INTO STRICT turma_reconciliada FROM public.operacoes_criacao_grupo_whatsapp op
        WHERE op.id=o AND op.execucao_integracao_id IS NULL;
      PERFORM pg_advisory_xact_lock(hashtextextended(turma_reconciliada::text,0));
      lease_reconciliado:=gen_random_uuid();
      PERFORM set_config('magika.reconciliacao_multipla',o::text,true);
      UPDATE public.operacoes_criacao_grupo_whatsapp op
      SET status='grupo_criado',worker_id=w,lease_token=lease_reconciliado,
        lease_expires_at=clock_timestamp()+interval '2 minutes'
      WHERE op.id=o AND op.execucao_integracao_id IS NULL AND op.status='indeterminada'
        AND op.whatsapp_group_jid=jid_reconciliado
        AND EXISTS(SELECT 1 FROM public.participantes_criacao_grupo_whatsapp p WHERE p.operacao_criacao_id=o);
      IF NOT FOUND THEN RAISE EXCEPTION 'Operacao multipla ou JID indisponivel.'; END IF;
      PERFORM set_config('magika.reconciliacao_multipla','',true);
      UPDATE magika_private.titulares_operacionais t SET lease_token=lease_reconciliado
      WHERE t.fila='criacao' AND t.operacao_id=o AND t.worker_id=w AND t.usuario_id=ator;
      IF NOT FOUND THEN RAISE EXCEPTION 'Titularidade operacional indisponivel' USING ERRCODE='42501'; END IF;
      resposta:=to_jsonb(public.confirmar_criacao_grupo_whatsapp_multipla(o,w,lease_reconciliado,evidencia));
  END CASE;
  IF fase='claim' THEN
    reserva:=CASE WHEN jsonb_typeof(resposta)='array' THEN resposta->0 ELSE resposta END;
    IF reserva->>'lease_token' IS NOT NULL
      AND (v_fila='participacao' OR reserva->>'status'='reserva_adquirida') THEN
      INSERT INTO magika_private.titulares_operacionais(fila,operacao_id,worker_id,usuario_id,lease_token)
      VALUES(v_fila,(reserva->>'operacao_id')::uuid,w,ator,(reserva->>'lease_token')::uuid)
      ON CONFLICT ON CONSTRAINT titulares_operacionais_pkey DO UPDATE
        SET worker_id=excluded.worker_id,usuario_id=excluded.usuario_id,lease_token=excluded.lease_token;
    END IF;
  END IF;
  RETURN resposta;
END $$;
REVOKE ALL ON FUNCTION public.executar_rpc_worker_operacional(text,jsonb,uuid) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.executar_rpc_worker_operacional(text,jsonb,uuid) TO authenticated;

CREATE FUNCTION public.consultar_recuperacao_criacao_worker(p_operacao_id uuid,p_worker_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE evidencia jsonb;
BEGIN
  SELECT jsonb_build_object('operacao',jsonb_build_object(
    'id',o.id,'turma_id',o.turma_id,'nome_grupo',o.nome_grupo,'primeiro_aluno_id',o.primeiro_aluno_id,
    'primeiro_jid_planejado',o.primeiro_jid_planejado,'chamada_externa_iniciada_em',o.chamada_externa_iniciada_em,
    'whatsapp_group_jid',o.whatsapp_group_jid,'conta_criacao',o.conta_criacao,'referencia_criacao',o.referencia_criacao,
    'nome_enviado',o.nome_enviado,'status',o.status),
    'participantes',coalesce((
      SELECT jsonb_agg(jsonb_build_object('aluno_id',p.aluno_id,'jid_planejado',p.jid_planejado) ORDER BY p.ordem)
      FROM public.participantes_criacao_grupo_whatsapp p WHERE p.operacao_criacao_id=o.id),'[]'::jsonb))
  INTO evidencia
  FROM public.operacoes_criacao_grupo_whatsapp o
  JOIN magika_private.titulares_operacionais t ON t.fila='criacao' AND t.operacao_id=o.id
  WHERE o.id=p_operacao_id AND o.execucao_integracao_id IS NULL AND t.worker_id=p_worker_id
    AND t.usuario_id=auth.uid() AND o.status IN ('indeterminada','grupo_criado','concluida')
    AND o.chamada_externa_iniciada_em IS NOT NULL;
  IF evidencia IS NULL THEN
    RAISE EXCEPTION 'Recuperacao operacional indisponivel' USING ERRCODE='42501';
  END IF;
  RETURN evidencia;
END $$;
REVOKE ALL ON FUNCTION public.consultar_recuperacao_criacao_worker(uuid,uuid) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.consultar_recuperacao_criacao_worker(uuid,uuid) TO authenticated;

REVOKE EXECUTE ON FUNCTION
  public.reivindicar_inclusao_especifica_grupo_whatsapp(uuid,uuid,integer),
  public.reivindicar_remocao_especifica_grupo_whatsapp(uuid,uuid,integer),
  public.reivindicar_operacoes_grupo_whatsapp(uuid,integer,integer),
  public.reivindicar_remocoes_grupo_whatsapp(uuid,integer,integer),
  public.proxima_compensacao_whatsapp(),
  public.validar_primeira_concessao_antes_mutacao_whatsapp(uuid,uuid,uuid,text),
  public.validar_renovacao_antes_mutacao_whatsapp(uuid,uuid,uuid),
  public.transicionar_mutacao_whatsapp(uuid,uuid,uuid,text,text),
  public.finalizar_operacao_grupo_whatsapp(uuid,uuid,uuid,text,text,jsonb,integer),
  public.confirmar_inclusao_grupo_whatsapp(uuid,uuid,uuid,text,jsonb),
  public.confirmar_remocao_grupo_whatsapp(uuid,uuid,uuid,text,jsonb),
  public.reconciliar_remocao_grupo_whatsapp(uuid,boolean,jsonb,text),
  public.reservar_criacao_grupo_whatsapp(uuid,uuid,integer),
  public.reservar_criacao_grupo_whatsapp_multipla(uuid,uuid,integer,integer),
  public.validar_primeiro_aluno_criacao_grupo_whatsapp(uuid,uuid,uuid),
  public.preparar_correlacao_criacao_whatsapp(uuid,uuid,uuid,text,text,text,text),
  public.marcar_inicio_criacao_grupo_whatsapp(uuid,uuid,uuid),
  public.registrar_grupo_criado_whatsapp(uuid,uuid,uuid,text),
  public.confirmar_criacao_grupo_whatsapp(uuid,uuid,uuid,jsonb),
  public.confirmar_criacao_grupo_whatsapp_multipla(uuid,uuid,uuid,jsonb),
  public.marcar_falha_criacao_grupo_whatsapp(uuid,uuid,uuid,text),
  public.marcar_indeterminada_criacao_grupo_whatsapp(uuid,uuid,uuid,text,text),
  public.recuperar_jid_criacao_whatsapp(uuid,uuid,text,jsonb,jsonb),
  public.reconciliar_criacao_grupo_whatsapp(uuid,boolean,text,jsonb),
  public.reconciliar_criacao_grupo_whatsapp_multipla(uuid,jsonb)
FROM PUBLIC,anon,authenticated,service_role;

COMMIT;
