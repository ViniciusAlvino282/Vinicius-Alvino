-- Storage supplement for a separate trusted PostgreSQL database. Not a production migration.
-- Install only in an explicitly prepared disposable database.
BEGIN;
DO $$ BEGIN IF current_database() <> 'magika_drenagem_ci' THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $$;
CREATE SCHEMA evidencia_m08;
CREATE TABLE evidencia_m08.janelas (
 id text PRIMARY KEY CHECK (id ~ '^[A-Za-z0-9_.:-]{1,128}$'),
 contexto jsonb NOT NULL CHECK (jsonb_typeof(contexto)='object'),
 inicio timestamptz NOT NULL, fim timestamptz NOT NULL CHECK (fim>inicio),
 estado text NOT NULL DEFAULT 'ABERTA' CHECK (estado IN ('ABERTA','ENCERRADA','CONSUMIDA'))
);
CREATE TABLE evidencia_m08.checkpoints (
 janela text NOT NULL REFERENCES evidencia_m08.janelas(id),
 snapshot text NOT NULL CHECK (snapshot ~ '^[a-f0-9]{64}$'),
 quantidade integer NOT NULL CHECK (quantidade>=0),
 cabeca text NOT NULL CHECK (cabeca ~ '^[a-f0-9]{64}$'),
 PRIMARY KEY(janela,snapshot)
);
CREATE TABLE evidencia_m08.revogacoes (
 fingerprint text PRIMARY KEY CHECK (fingerprint ~ '^[a-f0-9]{64}$'),
 instante timestamptz NOT NULL DEFAULT clock_timestamp()
);
REVOKE ALL ON SCHEMA evidencia_m08 FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA evidencia_m08 FROM PUBLIC;
COMMIT;
