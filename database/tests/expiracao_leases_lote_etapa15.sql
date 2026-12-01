-- Complemento de regressao: somente catalogo descartavel, sem WhatsApp.
BEGIN;
DO $$
DECLARE
  aluno uuid;
  grupo constant uuid := '77777777-7777-4777-8777-777777777701';
  w uuid := gen_random_uuid();
  rival uuid := gen_random_uuid();
  token uuid;
  periodo uuid;
  alvo uuid;
  ac text;
  caso integer;
  estado public.operacoes_grupo_whatsapp%rowtype;
BEGIN
  IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' THEN
    RAISE EXCEPTION 'Banco descartavel obrigatorio';
  END IF;
  FOREACH ac IN ARRAY ARRAY['adicionar','remover'] LOOP
    FOR caso IN 1..4 LOOP
      aluno:=gen_random_uuid();
      token:=gen_random_uuid();
      INSERT INTO public.alunos(id,nome,telefone)
      VALUES(aluno,'Fixture lease lote','+5581700099'||CASE WHEN ac='adicionar' THEN '1' ELSE '2' END||caso::text);
      -- Reinsercao com periodo vencido satisfaz a integridade da fila sem
      -- tornar a inclusao elegivel. Remocao nao possui participacao.
      periodo:=null;
      IF ac='adicionar' THEN
        INSERT INTO public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status)
        VALUES(aluno,grupo,now()-interval '3 days',now()-interval '2 days','vencido')
        RETURNING id INTO periodo;
      END IF;
      -- O insert direto representa estados historicos; nao simula chamada real.
      INSERT INTO public.operacoes_grupo_whatsapp(
        aluno_id,grupo_id,acao,tipo_concessao,periodo_origem_id,status,worker_id,lease_token,lease_expires_at,
        chamada_externa_iniciada_em,mutacao_protocolo,mutacao_autorizada_em,
        mutacao_inicio_em,mutacao_titular,mutacao_credencial_hash)
      VALUES(aluno,grupo,ac,CASE WHEN ac='adicionar' THEN 'reinsercao' ELSE 'primeira_concessao' END,periodo,'processando',w,token,now()-interval '1 second',
        CASE WHEN caso IN (2,4) THEN now()-interval '2 seconds' END,
        caso IN (3,4),
        CASE WHEN caso=3 THEN now()-interval '3 seconds' END,
        CASE WHEN caso=3 THEN now()-interval '2 seconds' END,
        CASE WHEN caso=3 THEN w END,
        CASE WHEN caso=3 THEN encode(sha256(convert_to(token::text,'UTF8')),'hex') END)
      RETURNING id INTO alvo;
      IF ac='adicionar' THEN
        IF EXISTS(SELECT 1 FROM public.reivindicar_operacoes_grupo_whatsapp(rival,50,180) r WHERE r.operacao_id=alvo) THEN
          RAISE EXCEPTION 'Inclusao inelegivel reivindicada: caso %',caso;
        END IF;
      ELSE
        IF EXISTS(SELECT 1 FROM public.reivindicar_remocoes_grupo_whatsapp(rival,50,180) r WHERE r.operacao_id=alvo) THEN
          RAISE EXCEPTION 'Remocao inelegivel reivindicada: caso %',caso;
        END IF;
      END IF;
      SELECT * INTO STRICT estado FROM public.operacoes_grupo_whatsapp WHERE id=alvo;
      IF caso=4 THEN
        IF estado.status IS DISTINCT FROM 'processando' OR estado.lease_token IS DISTINCT FROM token
          OR estado.worker_id IS DISTINCT FROM w OR estado.lease_expires_at > now() THEN
          RAISE EXCEPTION 'Estado misto alterado: %',ac;
        END IF;
      ELSE
        IF estado.status IS DISTINCT FROM (CASE WHEN caso=1 THEN 'pendente' ELSE 'indeterminada' END)
          OR estado.worker_id IS NOT NULL OR estado.lease_token IS NOT NULL OR estado.lease_expires_at IS NOT NULL THEN
          RAISE EXCEPTION 'Expiracao em lote divergente: %, caso %, status %',ac,caso,estado.status;
        END IF;
      END IF;
      IF caso=3 THEN
        IF public.transicionar_mutacao_whatsapp(alvo,rival,token,'retorno') IS DISTINCT FROM false
          OR public.transicionar_mutacao_whatsapp(alvo,w,token,'retorno') IS DISTINCT FROM true THEN
          RAISE EXCEPTION 'Retorno tardio em lote nao preservou titular: %',ac;
        END IF;
      END IF;
    END LOOP;
  END LOOP;
  RAISE NOTICE 'OK: oito cenarios de expiracao em lote, incluindo marcadores mistos e retorno tardio';
END $$;
ROLLBACK;
