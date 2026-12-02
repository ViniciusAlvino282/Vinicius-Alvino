DO $teste$
DECLARE
  contagens jsonb;
BEGIN
  SELECT jsonb_object_agg(nome_grupo,tentativas_externas) INTO contagens
  FROM public.operacoes_criacao_grupo_whatsapp
  WHERE nome_grupo LIKE 'H1 historico %';
  -- Sem marcador, somente o recibo legado de ausencia conclusiva preserva a contagem.
  IF contagens IS DISTINCT FROM '{
    "H1 historico reserva":0,
    "H1 historico inicio":1,
    "H1 historico ausencia":1,
    "H1 historico inicio e recibo":1,
    "H1 historico recibo excepcional":0
  }'::jsonb THEN
    RAISE EXCEPTION 'Contagem historica divergente: %',contagens;
  END IF;
END $teste$;
