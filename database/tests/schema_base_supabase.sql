-- MAGIKA CRM — schema-base da aplicacao, exportado de public no Supabase em 2026-11-17.
-- Somente DDL: nenhum registro de aluno, pagamento, matricula ou outro dado foi exportado.
-- Este snapshot ja inclui o estado atual apos as sete migrations consideradas aplicadas.
-- Em banco local NOVO, restaurar este arquivo e aplicar SOMENTE as duas migrations pendentes:
--   20261119210000_criacao_grupo_whatsapp_por_turma.sql
--   20261119220000_concessoes_confirmacao_reconciliacao_v2.sql
-- Snapshot gerado por catalogos PostgreSQL. Revisar antes de reutilizar em outro ambiente.

DO $roles$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN EXECUTE 'CREATE ROLE anon NOLOGIN'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN EXECUTE 'CREATE ROLE authenticated NOLOGIN'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN EXECUTE 'CREATE ROLE service_role NOLOGIN'; END IF;
END; $roles$;

SET search_path = public, extensions;

CREATE TABLE public."alunos" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "nome" text NOT NULL,
  "email" text,
  "telefone" text,
  "observacoes" text,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  "updated_at" timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT "alunos_pkey" PRIMARY KEY (id)
);
ALTER TABLE public."alunos" ENABLE ROW LEVEL SECURITY;

CREATE TABLE public."cursos" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "nome" text NOT NULL,
  "descricao" text,
  "formato" text DEFAULT 'turma'::text NOT NULL,
  "ativo" boolean DEFAULT true NOT NULL,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT "cursos_formato_check" CHECK (formato = ANY (ARRAY['gravado'::text, 'turma'::text, 'hibrido'::text])),
  CONSTRAINT "cursos_pkey" PRIMARY KEY (id)
);
ALTER TABLE public."cursos" ENABLE ROW LEVEL SECURITY;

CREATE TABLE public."grupos_whatsapp" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "turma_id" uuid,
  "nome" text NOT NULL,
  "identificador_externo" text,
  "link_convite" text,
  "ativo" boolean DEFAULT true NOT NULL,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  "whatsapp_group_id" text,
  "autorizado" boolean DEFAULT false NOT NULL,
  "disponivel_no_whatsapp" boolean,
  "modo_operacao" text DEFAULT 'somente_leitura'::text NOT NULL,
  "autorizado_em" timestamp with time zone,
  "ultima_verificacao_em" timestamp with time zone,
  "updated_at" timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT "grupos_whatsapp_identificador_externo_key" UNIQUE (identificador_externo),
  CONSTRAINT "grupos_whatsapp_modo_operacao_check" CHECK (modo_operacao = ANY (ARRAY['somente_leitura'::text, 'operacao_controlada'::text, 'desativado'::text])),
  CONSTRAINT "grupos_whatsapp_pkey" PRIMARY KEY (id)
);
ALTER TABLE public."grupos_whatsapp" ENABLE ROW LEVEL SECURITY;

CREATE TABLE public."matriculas" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "aluno_id" uuid NOT NULL,
  "curso_id" uuid NOT NULL,
  "turma_id" uuid,
  "produto_id" uuid,
  "status" text DEFAULT 'solicitada'::text NOT NULL,
  "data_matricula" date DEFAULT CURRENT_DATE NOT NULL,
  "observacoes" text,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT "matriculas_pkey" PRIMARY KEY (id),
  CONSTRAINT "matriculas_status_check" CHECK (status = ANY (ARRAY['solicitada'::text, 'ativa'::text, 'concluida'::text, 'cancelada'::text, 'suspensa'::text]))
);
ALTER TABLE public."matriculas" ENABLE ROW LEVEL SECURITY;

CREATE TABLE public."notificacoes" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "aluno_id" uuid NOT NULL,
  "grupo_id" uuid,
  "periodo_acesso_id" uuid,
  "tipo" text NOT NULL,
  "canal" text NOT NULL,
  "status" text DEFAULT 'pendente'::text NOT NULL,
  "chave_evento" text NOT NULL,
  "mensagem" text,
  "dados" jsonb DEFAULT '{}'::jsonb NOT NULL,
  "agendada_para" timestamp with time zone DEFAULT now() NOT NULL,
  "enviada_em" timestamp with time zone,
  "tentativas" integer DEFAULT 0 NOT NULL,
  "id_externo" text,
  "ultimo_erro" text,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  "updated_at" timestamp with time zone DEFAULT now() NOT NULL,
  "worker_id" uuid,
  "lease_token" uuid,
  "lease_expires_at" timestamp with time zone,
  "envio_iniciado_em" timestamp with time zone,
  CONSTRAINT "notificacoes_canal_check" CHECK (canal = ANY (ARRAY['whatsapp'::text, 'telegram'::text, 'email'::text, 'interno'::text])),
  CONSTRAINT "notificacoes_chave_evento_key" UNIQUE (chave_evento),
  CONSTRAINT "notificacoes_envio_consistente" CHECK (status <> 'enviada'::text OR enviada_em IS NOT NULL),
  CONSTRAINT "notificacoes_pkey" PRIMARY KEY (id),
  CONSTRAINT "notificacoes_status_check" CHECK (status = ANY (ARRAY['pendente'::text, 'processando'::text, 'enviada'::text, 'falha'::text, 'cancelada'::text, 'resultado_indeterminado'::text])),
  CONSTRAINT "notificacoes_tentativas_check" CHECK (tentativas >= 0),
  CONSTRAINT "notificacoes_tipo_check" CHECK (tipo = ANY (ARRAY['acesso_proximo_vencimento'::text, 'acesso_vencido'::text, 'renovacao_confirmada'::text, 'remocao_pendente'::text, 'mensagem_manual'::text]))
);
ALTER TABLE public."notificacoes" ENABLE ROW LEVEL SECURITY;

CREATE TABLE public."operacoes_grupo_whatsapp" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "pagamento_id" uuid,
  "matricula_id" uuid,
  "aluno_id" uuid NOT NULL,
  "grupo_id" uuid NOT NULL,
  "acao" text DEFAULT 'adicionar'::text NOT NULL,
  "status" text DEFAULT 'pendente'::text NOT NULL,
  "tentativas" integer DEFAULT 0 NOT NULL,
  "agendada_para" timestamp with time zone DEFAULT now() NOT NULL,
  "worker_id" uuid,
  "lease_token" uuid,
  "lease_expires_at" timestamp with time zone,
  "iniciado_em" timestamp with time zone,
  "concluido_em" timestamp with time zone,
  "id_externo" text,
  "resultado" jsonb DEFAULT '{}'::jsonb NOT NULL,
  "ultimo_erro" text,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  "updated_at" timestamp with time zone DEFAULT now() NOT NULL,
  "tipo_concessao" text DEFAULT 'primeira_concessao'::text NOT NULL,
  "periodo_origem_id" uuid,
  "chave_idempotencia" uuid,
  "periodo_base_id" uuid,
  CONSTRAINT "operacoes_grupo_whatsapp_acao_check" CHECK (acao = ANY (ARRAY['adicionar'::text, 'remover'::text])),
  CONSTRAINT "operacoes_grupo_whatsapp_pagamento_grupo_acao_key" UNIQUE (pagamento_id, grupo_id, acao),
  CONSTRAINT "operacoes_grupo_whatsapp_periodo_base_tipo_check" CHECK (tipo_concessao = 'renovacao'::text AND periodo_base_id IS NOT NULL OR tipo_concessao <> 'renovacao'::text AND periodo_base_id IS NULL),
  CONSTRAINT "operacoes_grupo_whatsapp_pkey" PRIMARY KEY (id),
  CONSTRAINT "operacoes_grupo_whatsapp_referencias_por_acao_check" CHECK (acao = 'adicionar'::text AND (tipo_concessao = 'primeira_concessao'::text AND pagamento_id IS NOT NULL AND matricula_id IS NOT NULL AND periodo_origem_id IS NULL OR tipo_concessao = 'renovacao'::text AND pagamento_id IS NOT NULL AND matricula_id IS NULL AND periodo_origem_id IS NULL OR tipo_concessao = 'reinsercao'::text AND pagamento_id IS NULL AND matricula_id IS NULL AND periodo_origem_id IS NOT NULL) OR acao = 'remover'::text AND tipo_concessao = 'primeira_concessao'::text AND pagamento_id IS NULL AND matricula_id IS NULL AND periodo_origem_id IS NULL),
  CONSTRAINT "operacoes_grupo_whatsapp_status_check" CHECK (status = ANY (ARRAY['pendente'::text, 'processando'::text, 'concluida'::text, 'falha'::text, 'indeterminada'::text, 'cancelada'::text])),
  CONSTRAINT "operacoes_grupo_whatsapp_tentativas_check" CHECK (tentativas >= 0),
  CONSTRAINT "operacoes_grupo_whatsapp_tipo_concessao_check" CHECK (tipo_concessao = ANY (ARRAY['primeira_concessao'::text, 'renovacao'::text, 'reinsercao'::text]))
);
ALTER TABLE public."operacoes_grupo_whatsapp" ENABLE ROW LEVEL SECURITY;

CREATE TABLE public."pagamentos" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "aluno_id" uuid NOT NULL,
  "produto_id" uuid,
  "matricula_id" uuid,
  "valor" numeric(12,2) NOT NULL,
  "moeda" text DEFAULT 'BRL'::text NOT NULL,
  "status" text DEFAULT 'pendente'::text NOT NULL,
  "provedor" text DEFAULT 'manual'::text NOT NULL,
  "referencia_externa" text,
  "pago_em" timestamp with time zone,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  "comprado_em" timestamp with time zone DEFAULT now() NOT NULL,
  "duracao_dias_contratada" integer,
  CONSTRAINT "pagamentos_pkey" PRIMARY KEY (id),
  CONSTRAINT "pagamentos_provedor_check" CHECK (provedor = ANY (ARRAY['manual'::text, 'mercado_pago'::text, 'hotmart'::text, 'outro'::text])),
  CONSTRAINT "pagamentos_status_check" CHECK (status = ANY (ARRAY['pendente'::text, 'aprovado'::text, 'recusado'::text, 'estornado'::text, 'cancelado'::text])),
  CONSTRAINT "pagamentos_valor_check" CHECK (valor >= 0::numeric)
);
ALTER TABLE public."pagamentos" ENABLE ROW LEVEL SECURITY;

CREATE TABLE public."participacoes_grupo" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "aluno_id" uuid NOT NULL,
  "grupo_id" uuid NOT NULL,
  "status" text DEFAULT 'pendente'::text NOT NULL,
  "entrou_em" timestamp with time zone,
  "saiu_em" timestamp with time zone,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  "reinserido_em" timestamp with time zone,
  CONSTRAINT "participacoes_grupo_check" CHECK (saiu_em IS NULL OR entrou_em IS NULL OR saiu_em >= entrou_em),
  CONSTRAINT "participacoes_grupo_pkey" PRIMARY KEY (id),
  CONSTRAINT "participacoes_grupo_status_check" CHECK (status = ANY (ARRAY['pendente'::text, 'membro'::text, 'remocao_pendente'::text, 'removido'::text]))
);
ALTER TABLE public."participacoes_grupo" ENABLE ROW LEVEL SECURITY;

CREATE TABLE public."periodos_acesso" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "aluno_id" uuid NOT NULL,
  "matricula_id" uuid,
  "grupo_id" uuid,
  "pagamento_id" uuid,
  "inicio_em" timestamp with time zone DEFAULT now() NOT NULL,
  "termina_em" timestamp with time zone NOT NULL,
  "status" text DEFAULT 'ativo'::text NOT NULL,
  "renovado_de" uuid,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT "periodos_acesso_check" CHECK (termina_em > inicio_em),
  CONSTRAINT "periodos_acesso_pkey" PRIMARY KEY (id),
  CONSTRAINT "periodos_acesso_status_check" CHECK (status = ANY (ARRAY['agendado'::text, 'ativo'::text, 'vencido'::text, 'cancelado'::text]))
);
ALTER TABLE public."periodos_acesso" ENABLE ROW LEVEL SECURITY;

CREATE TABLE public."produtos" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "curso_id" uuid,
  "turma_id" uuid,
  "nome" text NOT NULL,
  "tipo" text NOT NULL,
  "descricao" text,
  "preco" numeric(12,2) DEFAULT 0 NOT NULL,
  "duracao_dias" integer,
  "ativo" boolean DEFAULT true NOT NULL,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT "produtos_check" CHECK (turma_id IS NULL OR curso_id IS NOT NULL),
  CONSTRAINT "produtos_duracao_dias_check" CHECK (duracao_dias IS NULL OR duracao_dias > 0),
  CONSTRAINT "produtos_pkey" PRIMARY KEY (id),
  CONSTRAINT "produtos_preco_check" CHECK (preco >= 0::numeric),
  CONSTRAINT "produtos_tipo_check" CHECK (tipo = ANY (ARRAY['curso_gravado'::text, 'matricula_turma'::text, 'periodo_acesso'::text]))
);
ALTER TABLE public."produtos" ENABLE ROW LEVEL SECURITY;

CREATE TABLE public."turmas" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "curso_id" uuid NOT NULL,
  "nome" text NOT NULL,
  "data_inicio" date,
  "data_fim" date,
  "status" text DEFAULT 'planejada'::text NOT NULL,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  "inicio_em" timestamp with time zone,
  "fuso_horario" text DEFAULT 'America/Recife'::text NOT NULL,
  CONSTRAINT "turmas_check" CHECK (data_fim IS NULL OR data_inicio IS NULL OR data_fim >= data_inicio),
  CONSTRAINT "turmas_pkey" PRIMARY KEY (id),
  CONSTRAINT "turmas_status_check" CHECK (status = ANY (ARRAY['planejada'::text, 'ativa'::text, 'concluida'::text, 'cancelada'::text]))
);
ALTER TABLE public."turmas" ENABLE ROW LEVEL SECURITY;

CREATE TABLE public."turmas_grupos_whatsapp" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "turma_id" uuid NOT NULL,
  "grupo_whatsapp_id" uuid NOT NULL,
  "ativo" boolean DEFAULT true NOT NULL,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  "updated_at" timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT "turmas_grupos_whatsapp_pkey" PRIMARY KEY (id),
  CONSTRAINT "turmas_grupos_whatsapp_turma_grupo_uidx" UNIQUE (turma_id, grupo_whatsapp_id)
);
ALTER TABLE public."turmas_grupos_whatsapp" ENABLE ROW LEVEL SECURITY;

ALTER TABLE public."grupos_whatsapp" ADD CONSTRAINT "grupos_whatsapp_turma_id_fkey" FOREIGN KEY (turma_id) REFERENCES turmas(id) ON DELETE SET NULL;
ALTER TABLE public."matriculas" ADD CONSTRAINT "matriculas_aluno_id_fkey" FOREIGN KEY (aluno_id) REFERENCES alunos(id) ON DELETE RESTRICT;
ALTER TABLE public."matriculas" ADD CONSTRAINT "matriculas_curso_id_fkey" FOREIGN KEY (curso_id) REFERENCES cursos(id) ON DELETE RESTRICT;
ALTER TABLE public."matriculas" ADD CONSTRAINT "matriculas_produto_id_fkey" FOREIGN KEY (produto_id) REFERENCES produtos(id) ON DELETE SET NULL;
ALTER TABLE public."matriculas" ADD CONSTRAINT "matriculas_turma_id_fkey" FOREIGN KEY (turma_id) REFERENCES turmas(id) ON DELETE RESTRICT;
ALTER TABLE public."notificacoes" ADD CONSTRAINT "notificacoes_aluno_id_fkey" FOREIGN KEY (aluno_id) REFERENCES alunos(id) ON DELETE CASCADE;
ALTER TABLE public."notificacoes" ADD CONSTRAINT "notificacoes_grupo_id_fkey" FOREIGN KEY (grupo_id) REFERENCES grupos_whatsapp(id) ON DELETE SET NULL;
ALTER TABLE public."notificacoes" ADD CONSTRAINT "notificacoes_periodo_acesso_id_fkey" FOREIGN KEY (periodo_acesso_id) REFERENCES periodos_acesso(id) ON DELETE SET NULL;
ALTER TABLE public."operacoes_grupo_whatsapp" ADD CONSTRAINT "operacoes_grupo_whatsapp_aluno_id_fkey" FOREIGN KEY (aluno_id) REFERENCES alunos(id) ON DELETE RESTRICT;
ALTER TABLE public."operacoes_grupo_whatsapp" ADD CONSTRAINT "operacoes_grupo_whatsapp_grupo_id_fkey" FOREIGN KEY (grupo_id) REFERENCES grupos_whatsapp(id) ON DELETE RESTRICT;
ALTER TABLE public."operacoes_grupo_whatsapp" ADD CONSTRAINT "operacoes_grupo_whatsapp_matricula_id_fkey" FOREIGN KEY (matricula_id) REFERENCES matriculas(id) ON DELETE RESTRICT;
ALTER TABLE public."operacoes_grupo_whatsapp" ADD CONSTRAINT "operacoes_grupo_whatsapp_pagamento_id_fkey" FOREIGN KEY (pagamento_id) REFERENCES pagamentos(id) ON DELETE RESTRICT;
ALTER TABLE public."operacoes_grupo_whatsapp" ADD CONSTRAINT "operacoes_grupo_whatsapp_periodo_base_fkey" FOREIGN KEY (periodo_base_id) REFERENCES periodos_acesso(id) ON DELETE RESTRICT;
ALTER TABLE public."operacoes_grupo_whatsapp" ADD CONSTRAINT "operacoes_grupo_whatsapp_periodo_origem_fkey" FOREIGN KEY (periodo_origem_id) REFERENCES periodos_acesso(id) ON DELETE RESTRICT;
ALTER TABLE public."pagamentos" ADD CONSTRAINT "pagamentos_aluno_id_fkey" FOREIGN KEY (aluno_id) REFERENCES alunos(id) ON DELETE RESTRICT;
ALTER TABLE public."pagamentos" ADD CONSTRAINT "pagamentos_matricula_id_fkey" FOREIGN KEY (matricula_id) REFERENCES matriculas(id) ON DELETE SET NULL;
ALTER TABLE public."pagamentos" ADD CONSTRAINT "pagamentos_produto_id_fkey" FOREIGN KEY (produto_id) REFERENCES produtos(id) ON DELETE SET NULL;
ALTER TABLE public."participacoes_grupo" ADD CONSTRAINT "participacoes_grupo_aluno_id_fkey" FOREIGN KEY (aluno_id) REFERENCES alunos(id) ON DELETE RESTRICT;
ALTER TABLE public."participacoes_grupo" ADD CONSTRAINT "participacoes_grupo_grupo_id_fkey" FOREIGN KEY (grupo_id) REFERENCES grupos_whatsapp(id) ON DELETE RESTRICT;
ALTER TABLE public."periodos_acesso" ADD CONSTRAINT "periodos_acesso_aluno_id_fkey" FOREIGN KEY (aluno_id) REFERENCES alunos(id) ON DELETE RESTRICT;
ALTER TABLE public."periodos_acesso" ADD CONSTRAINT "periodos_acesso_grupo_id_fkey" FOREIGN KEY (grupo_id) REFERENCES grupos_whatsapp(id) ON DELETE SET NULL;
ALTER TABLE public."periodos_acesso" ADD CONSTRAINT "periodos_acesso_matricula_id_fkey" FOREIGN KEY (matricula_id) REFERENCES matriculas(id) ON DELETE SET NULL;
ALTER TABLE public."periodos_acesso" ADD CONSTRAINT "periodos_acesso_pagamento_id_fkey" FOREIGN KEY (pagamento_id) REFERENCES pagamentos(id) ON DELETE SET NULL;
ALTER TABLE public."periodos_acesso" ADD CONSTRAINT "periodos_acesso_renovado_de_fkey" FOREIGN KEY (renovado_de) REFERENCES periodos_acesso(id) ON DELETE SET NULL;
ALTER TABLE public."produtos" ADD CONSTRAINT "produtos_curso_id_fkey" FOREIGN KEY (curso_id) REFERENCES cursos(id) ON DELETE RESTRICT;
ALTER TABLE public."produtos" ADD CONSTRAINT "produtos_turma_id_fkey" FOREIGN KEY (turma_id) REFERENCES turmas(id) ON DELETE RESTRICT;
ALTER TABLE public."turmas" ADD CONSTRAINT "turmas_curso_id_fkey" FOREIGN KEY (curso_id) REFERENCES cursos(id) ON DELETE RESTRICT;
ALTER TABLE public."turmas_grupos_whatsapp" ADD CONSTRAINT "turmas_grupos_whatsapp_grupo_whatsapp_id_fkey" FOREIGN KEY (grupo_whatsapp_id) REFERENCES grupos_whatsapp(id) ON DELETE CASCADE;
ALTER TABLE public."turmas_grupos_whatsapp" ADD CONSTRAINT "turmas_grupos_whatsapp_turma_id_fkey" FOREIGN KEY (turma_id) REFERENCES turmas(id) ON DELETE CASCADE;

CREATE INDEX grupos_whatsapp_autorizados_idx ON public.grupos_whatsapp USING btree (autorizado, ativo) WHERE ((autorizado = true) AND (ativo = true));
CREATE UNIQUE INDEX grupos_whatsapp_whatsapp_group_id_uidx ON public.grupos_whatsapp USING btree (whatsapp_group_id) WHERE (whatsapp_group_id IS NOT NULL);
CREATE INDEX idx_matriculas_aluno_id ON public.matriculas USING btree (aluno_id);
CREATE INDEX idx_matriculas_turma_id ON public.matriculas USING btree (turma_id);
CREATE INDEX idx_notificacoes_aluno_data ON public.notificacoes USING btree (aluno_id, created_at DESC);
CREATE INDEX idx_notificacoes_fila ON public.notificacoes USING btree (status, agendada_para) WHERE (status = ANY (ARRAY['pendente'::text, 'falha'::text]));
CREATE INDEX idx_notificacoes_lease_expiracao ON public.notificacoes USING btree (lease_expires_at) WHERE (status = 'processando'::text);
CREATE INDEX idx_notificacoes_periodo ON public.notificacoes USING btree (periodo_acesso_id) WHERE (periodo_acesso_id IS NOT NULL);
CREATE INDEX idx_operacoes_grupo_whatsapp_aluno_grupo ON public.operacoes_grupo_whatsapp USING btree (aluno_id, grupo_id, created_at DESC);
CREATE INDEX idx_operacoes_grupo_whatsapp_fila ON public.operacoes_grupo_whatsapp USING btree (status, agendada_para, created_at) WHERE (status = ANY (ARRAY['pendente'::text, 'falha'::text]));
CREATE UNIQUE INDEX operacoes_grupo_whatsapp_chave_idempotencia_uidx ON public.operacoes_grupo_whatsapp USING btree (chave_idempotencia) WHERE (chave_idempotencia IS NOT NULL);
CREATE INDEX operacoes_grupo_whatsapp_concessao_pendente_idx ON public.operacoes_grupo_whatsapp USING btree (aluno_id, grupo_id, tipo_concessao, status) WHERE (acao = 'adicionar'::text);
CREATE INDEX operacoes_grupo_whatsapp_periodo_base_idx ON public.operacoes_grupo_whatsapp USING btree (periodo_base_id) WHERE (periodo_base_id IS NOT NULL);
CREATE INDEX operacoes_grupo_whatsapp_periodo_origem_idx ON public.operacoes_grupo_whatsapp USING btree (periodo_origem_id) WHERE (periodo_origem_id IS NOT NULL);
CREATE UNIQUE INDEX operacoes_grupo_whatsapp_remocao_ativa_uidx ON public.operacoes_grupo_whatsapp USING btree (aluno_id, grupo_id, acao) WHERE ((acao = 'remover'::text) AND (status = ANY (ARRAY['pendente'::text, 'processando'::text, 'falha'::text, 'indeterminada'::text])));
CREATE INDEX idx_pagamentos_aluno_id ON public.pagamentos USING btree (aluno_id);
CREATE INDEX idx_pagamentos_status ON public.pagamentos USING btree (status);
CREATE UNIQUE INDEX ux_pagamentos_provedor_referencia ON public.pagamentos USING btree (provedor, referencia_externa) WHERE (referencia_externa IS NOT NULL);
CREATE INDEX idx_participacoes_aluno_grupo ON public.participacoes_grupo USING btree (aluno_id, grupo_id);
CREATE INDEX idx_participacoes_status ON public.participacoes_grupo USING btree (status);
CREATE UNIQUE INDEX participacoes_grupo_aluno_grupo_uidx ON public.participacoes_grupo USING btree (aluno_id, grupo_id);
CREATE INDEX idx_periodos_acesso_aluno_id ON public.periodos_acesso USING btree (aluno_id);
CREATE INDEX idx_periodos_acesso_grupo_id ON public.periodos_acesso USING btree (grupo_id);
CREATE INDEX idx_periodos_acesso_termina_em ON public.periodos_acesso USING btree (termina_em);
CREATE UNIQUE INDEX periodos_acesso_pagamento_grupo_uidx ON public.periodos_acesso USING btree (pagamento_id, grupo_id) WHERE (pagamento_id IS NOT NULL);
CREATE INDEX idx_produtos_curso_id ON public.produtos USING btree (curso_id);
CREATE INDEX idx_turmas_curso_id ON public.turmas USING btree (curso_id);
CREATE INDEX turmas_grupos_whatsapp_grupo_idx ON public.turmas_grupos_whatsapp USING btree (grupo_whatsapp_id);

CREATE OR REPLACE FUNCTION public.ativar_matricula_apos_pagamento()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_grupo record;
  v_duracao integer;
  v_status_matricula text;
  v_periodo public.periodos_acesso%rowtype;
  v_produto public.produtos%rowtype;
begin
  if new.status <> 'aprovado' then
    return new;
  end if;

  if tg_op = 'UPDATE'
     and old.status = 'aprovado'
     and old.matricula_id is not distinct from new.matricula_id then
    return new;
  end if;

  if new.matricula_id is not null then
    update public.matriculas
       set status = 'ativa'
     where id = new.matricula_id
       and aluno_id = new.aluno_id
       and status in ('solicitada', 'suspensa');

    select m.status into v_status_matricula
    from public.matriculas m
    where m.id = new.matricula_id
      and m.aluno_id = new.aluno_id;

    if not found then
      raise exception 'Matricula % nao encontrada para o pagamento %.', new.matricula_id, new.id;
    end if;

    if v_status_matricula <> 'ativa' then
      return new;
    end if;

    select coalesce(nullif(new.duracao_dias_contratada, 0), pr.duracao_dias)
      into v_duracao
    from public.matriculas m
    join public.produtos pr on pr.id = coalesce(m.produto_id, new.produto_id)
    where m.id = new.matricula_id and m.aluno_id = new.aluno_id;

    if v_duracao is null or v_duracao <= 0 then
      raise exception 'Duracao contratada invalida para a matricula %.', new.matricula_id;
    end if;

    if new.duracao_dias_contratada is distinct from v_duracao then
      update public.pagamentos
         set duracao_dias_contratada = v_duracao
       where id = new.id
         and duracao_dias_contratada is distinct from v_duracao;
    end if;

    for v_grupo in
      select g.id as grupo_id
      from public.matriculas m
      join public.turmas_grupos_whatsapp tg
        on tg.turma_id = m.turma_id and tg.ativo = true
      join public.grupos_whatsapp g
        on g.id = tg.grupo_whatsapp_id and g.ativo = true
      where m.id = new.matricula_id and m.aluno_id = new.aluno_id
    loop
      perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(new.aluno_id::text || ':' || v_grupo.grupo_id::text, 0)
      );

      update public.operacoes_grupo_whatsapp
      set status = 'cancelada',
          worker_id = null, lease_token = null, lease_expires_at = null,
          updated_at = pg_catalog.now(),
          ultimo_erro = 'Cancelada por nova concessao de acesso.'
      where aluno_id = new.aluno_id and grupo_id = v_grupo.grupo_id
        and acao = 'remover' and status in ('pendente','falha');

      insert into public.participacoes_grupo(aluno_id, grupo_id, status)
      select new.aluno_id, v_grupo.grupo_id, 'pendente'
      where not exists (
        select 1 from public.participacoes_grupo p
        where p.aluno_id = new.aluno_id and p.grupo_id = v_grupo.grupo_id
      );

      insert into public.operacoes_grupo_whatsapp(
        pagamento_id, matricula_id, aluno_id, grupo_id, acao, status, tipo_concessao
      )
      select new.id, new.matricula_id, new.aluno_id, v_grupo.grupo_id,
             'adicionar', 'pendente', 'primeira_concessao'
      where exists (
        select 1 from public.grupos_whatsapp g
        where g.id = v_grupo.grupo_id and g.ativo = true and g.autorizado = true
          and g.disponivel_no_whatsapp = true
          and g.modo_operacao = 'operacao_controlada'
          and right(g.whatsapp_group_id, 5) = '@g.us'
      )
      on conflict (pagamento_id, grupo_id, acao) do nothing;
    end loop;

    return new;
  end if;

  -- Pagamento sem matricula e valido como renovacao somente para produto periodo_acesso.
  select pr.* into v_produto
  from public.produtos pr
  where pr.id = new.produto_id and pr.tipo = 'periodo_acesso';

  if not found then
    return new;
  end if;

  v_duracao := coalesce(
    nullif(new.duracao_dias_contratada, 0),
    v_produto.duracao_dias
  );

  if v_duracao is null or v_duracao <= 0 then
    raise exception 'Duracao contratada invalida para renovacao do pagamento %.', new.id;
  end if;

  if new.duracao_dias_contratada is distinct from v_duracao then
    update public.pagamentos
       set duracao_dias_contratada = v_duracao
     where id = new.id
       and duracao_dias_contratada is distinct from v_duracao;
  end if;

  for v_periodo in
    select pa.*
    from public.periodos_acesso pa
    join public.grupos_whatsapp g on g.id = pa.grupo_id
    left join public.turmas t on t.id = g.turma_id
    where pa.aluno_id = new.aluno_id
      and pa.status in ('ativo','agendado')
      and pa.termina_em > pg_catalog.now()
      and (v_produto.turma_id is null or t.id = v_produto.turma_id)
      and (v_produto.curso_id is null or t.curso_id = v_produto.curso_id)
    order by pa.termina_em desc
  loop
    if v_periodo.grupo_id is null then
      continue;
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended(new.aluno_id::text || ':' || v_periodo.grupo_id::text, 0)
    );

    insert into public.operacoes_grupo_whatsapp(
      pagamento_id, matricula_id, aluno_id, grupo_id, acao, status,
      tipo_concessao, periodo_base_id
    )
    select new.id, null, new.aluno_id, v_periodo.grupo_id,
           'adicionar', 'pendente', 'renovacao', v_periodo.id
    where exists (
      select 1 from public.grupos_whatsapp g
      where g.id = v_periodo.grupo_id and g.ativo = true and g.autorizado = true
        and g.disponivel_no_whatsapp = true
        and g.modo_operacao = 'operacao_controlada'
        and right(g.whatsapp_group_id, 5) = '@g.us'
    )
    on conflict (pagamento_id, grupo_id, acao) do nothing;
  end loop;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.confirmar_inclusao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_id_externo text DEFAULT NULL::text, p_resultado jsonb DEFAULT '{}'::jsonb)
 RETURNS TABLE(operacao_id uuid, participacao_id uuid, periodo_acesso_id uuid, inicio_em timestamp with time zone, termina_em timestamp with time zone, status_periodo text, foi_reinsercao boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_pg public.pagamentos%rowtype;
  v_m public.matriculas%rowtype;
  v_t public.turmas%rowtype;
  v_g public.grupos_whatsapp%rowtype;
  v_part public.participacoes_grupo%rowtype;
  v_periodo public.periodos_acesso%rowtype;
  v_duracao integer;
  v_inicio timestamptz;
  v_fim timestamptz;
  v_fuso text;
  v_participacao_id uuid;
  v_periodo_id uuid;
  v_status_periodo text;
  v_reinsercao boolean := false;
  v_historico jsonb;
  v_evento jsonb;
begin
  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id;
  if not found or v_op.acao <> 'adicionar' then
    raise exception 'Operacao de inclusao nao encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_op.aluno_id::text || ':' || v_op.grupo_id::text, 0)
  );

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id
  for update;

  if v_op.status <> 'processando'
     or v_op.worker_id is distinct from p_worker_id
     or v_op.lease_token is distinct from p_lease_token
     or v_op.lease_expires_at is null
     or v_op.lease_expires_at <= pg_catalog.now() then
    raise exception 'Lease invalido, expirado ou pertencente a outro worker.';
  end if;

  if p_resultado is null
     or pg_catalog.jsonb_typeof(p_resultado) <> 'object'
     or coalesce((p_resultado->>'consulta_whatsapp_confirmada')::boolean, false) is not true
     or coalesce((p_resultado->>'membro_encontrado')::boolean, false) is not true
     or not (
       coalesce((p_resultado->>'membro_ja_estava_no_grupo')::boolean, false)
       or coalesce((p_resultado->>'consulta_posterior_confirmada')::boolean, false)
     ) then
    raise exception 'A inclusao exige evidencia conclusiva de presenca atual no WhatsApp.';
  end if;

  select * into v_g
  from public.grupos_whatsapp g
  where g.id = v_op.grupo_id and g.ativo = true and g.autorizado = true
    and g.disponivel_no_whatsapp = true
    and g.modo_operacao = 'operacao_controlada'
    and right(g.whatsapp_group_id, 5) = '@g.us';
  if not found then
    raise exception 'Grupo inativo, nao autorizado ou indisponivel.';
  end if;

  select * into v_part
  from public.participacoes_grupo
  where aluno_id = v_op.aluno_id and grupo_id = v_op.grupo_id
  order by created_at desc, id desc
  limit 1
  for update;

  v_reinsercao := v_op.tipo_concessao = 'reinsercao'
    or (found and (v_part.status = 'removido' or v_part.saiu_em is not null));

  if found then
    update public.participacoes_grupo
    set status = 'membro',
        entrou_em = coalesce(entrou_em, pg_catalog.now()),
        saiu_em = null,
        reinserido_em = case when v_reinsercao then pg_catalog.now() else reinserido_em end
    where id = v_part.id
    returning id into v_participacao_id;
  else
    insert into public.participacoes_grupo(aluno_id, grupo_id, status, entrou_em)
    values(v_op.aluno_id, v_op.grupo_id, 'membro', pg_catalog.now())
    returning id into v_participacao_id;
  end if;

  if v_op.tipo_concessao = 'reinsercao' then
    select * into v_periodo
    from public.periodos_acesso
    where id = v_op.periodo_origem_id
      and aluno_id = v_op.aluno_id and grupo_id = v_op.grupo_id
    for update;
    if not found or v_periodo.status not in ('ativo','agendado')
       or v_periodo.termina_em <= pg_catalog.now() then
      raise exception 'Periodo original nao esta vigente; reinsercao bloqueada.';
    end if;
    v_periodo_id := v_periodo.id;
    v_inicio := v_periodo.inicio_em;
    v_fim := v_periodo.termina_em;
    v_status_periodo := v_periodo.status;

  elsif v_op.tipo_concessao = 'renovacao' then
    select * into v_pg
    from public.pagamentos
    where id = v_op.pagamento_id and aluno_id = v_op.aluno_id
      and status = 'aprovado' and matricula_id is null
    for update;
    if not found then raise exception 'Pagamento aprovado da renovacao nao encontrado.'; end if;

    select pr.duracao_dias into v_duracao
    from public.produtos pr
    where pr.id = v_pg.produto_id and pr.tipo = 'periodo_acesso';
    v_duracao := coalesce(nullif(v_pg.duracao_dias_contratada, 0), v_duracao);
    if v_duracao is null or v_duracao <= 0 then
      raise exception 'Duracao contratada da renovacao invalida.';
    end if;

    select * into v_periodo
    from public.periodos_acesso
    where id = v_op.periodo_base_id and aluno_id = v_op.aluno_id
      and grupo_id = v_op.grupo_id
    for update;
    if not found or v_periodo.status not in ('ativo','agendado')
       or v_periodo.termina_em <= pg_catalog.now() then
      raise exception 'Periodo-base da renovacao nao esta vigente.';
    end if;

    v_fuso := coalesce(
      (select t.fuso_horario from public.grupos_whatsapp g
       left join public.turmas t on t.id = g.turma_id where g.id = v_op.grupo_id),
      'America/Recife'
    );
    if not exists(select 1 from pg_catalog.pg_timezone_names z where z.name = v_fuso) then
      raise exception 'Fuso horario invalido.';
    end if;
    v_inicio := v_periodo.termina_em;
    v_fim := ((v_inicio at time zone v_fuso) + pg_catalog.make_interval(days => v_duracao)) at time zone v_fuso;
    if v_fim <= v_inicio then raise exception 'Termino calculado invalido para renovacao.'; end if;
    v_status_periodo := case when v_inicio > pg_catalog.now() then 'agendado' else 'ativo' end;

    insert into public.periodos_acesso(
      aluno_id, grupo_id, pagamento_id, inicio_em, termina_em, status, renovado_de
    ) values (
      v_op.aluno_id, v_op.grupo_id, v_op.pagamento_id,
      v_inicio, v_fim, v_status_periodo, v_periodo.id
    )
    returning id into v_periodo_id;

  elsif v_op.tipo_concessao = 'primeira_concessao' then
    select * into v_pg
    from public.pagamentos
    where id = v_op.pagamento_id and aluno_id = v_op.aluno_id
      and matricula_id = v_op.matricula_id and status = 'aprovado'
    for update;
    if not found then raise exception 'Pagamento aprovado da primeira concessao nao encontrado.'; end if;

    select * into v_m
    from public.matriculas
    where id = v_op.matricula_id and aluno_id = v_op.aluno_id and status = 'ativa';
    if not found then raise exception 'Matricula ativa nao encontrada.'; end if;

    select * into v_t from public.turmas where id = v_m.turma_id;
    if not found or v_t.inicio_em is null then
      raise exception 'Turma sem inicio_em oficial; concessao bloqueada.';
    end if;
    v_fuso := v_t.fuso_horario;
    if not exists(select 1 from pg_catalog.pg_timezone_names z where z.name = v_fuso) then
      raise exception 'Fuso horario da turma invalido.';
    end if;

    select pr.duracao_dias into v_duracao
    from public.produtos pr where pr.id = v_m.produto_id;
    v_duracao := coalesce(nullif(v_pg.duracao_dias_contratada, 0), v_duracao);
    if v_duracao is null or v_duracao <= 0 then
      raise exception 'Duracao contratada da primeira concessao invalida.';
    end if;

    v_inicio := v_t.inicio_em;
    v_fim := ((v_inicio at time zone v_fuso) + pg_catalog.make_interval(days => v_duracao)) at time zone v_fuso;
    if v_fim <= v_inicio then raise exception 'Termino calculado invalido para primeira concessao.'; end if;
    if v_fim <= pg_catalog.now() then
      raise exception 'A validade calculada a partir do inicio oficial da turma ja expirou.';
    end if;
    v_status_periodo := case when v_inicio > pg_catalog.now() then 'agendado' else 'ativo' end;

    insert into public.periodos_acesso(
      aluno_id, matricula_id, grupo_id, pagamento_id, inicio_em, termina_em, status
    ) values (
      v_op.aluno_id, v_op.matricula_id, v_op.grupo_id, v_op.pagamento_id,
      v_inicio, v_fim, v_status_periodo
    )
    on conflict (pagamento_id, grupo_id)
      where pagamento_id is not null and grupo_id is not null
    do nothing
    returning id into v_periodo_id;

    if v_periodo_id is null then
      select pa.id, pa.inicio_em, pa.termina_em, pa.status
        into v_periodo_id, v_inicio, v_fim, v_status_periodo
      from public.periodos_acesso pa
      where pa.pagamento_id = v_op.pagamento_id and pa.grupo_id = v_op.grupo_id
      limit 1;
    end if;
  else
    raise exception 'Tipo de concessao desconhecido.';
  end if;

  v_historico := case
    when pg_catalog.jsonb_typeof(v_op.resultado->'confirmacoes') = 'array'
      then v_op.resultado->'confirmacoes' else '[]'::jsonb
  end;
  v_evento := pg_catalog.jsonb_build_object(
    'registrada_em', pg_catalog.now(),
    'id_externo', p_id_externo,
    'evidencia_whatsapp', p_resultado,
    'tipo_concessao', v_op.tipo_concessao,
    'participacao_id', v_participacao_id,
    'periodo_acesso_id', v_periodo_id,
    'inicio_em', v_inicio,
    'termina_em', v_fim,
    'status_periodo', v_status_periodo
  );

  update public.operacoes_grupo_whatsapp
  set status = 'concluida',
      concluido_em = pg_catalog.now(),
      id_externo = p_id_externo,
      resultado = coalesce(v_op.resultado, '{}'::jsonb)
        || pg_catalog.jsonb_build_object(
          'confirmacoes', v_historico || pg_catalog.jsonb_build_array(v_evento)
        ),
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now(), ultimo_erro = null
  where id = v_op.id;

  return query select v_op.id, v_participacao_id, v_periodo_id,
    v_inicio, v_fim, v_status_periodo, v_reinsercao;
end;
$function$;

CREATE OR REPLACE FUNCTION public.confirmar_remocao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_id_externo text DEFAULT NULL::text, p_resultado jsonb DEFAULT '{}'::jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_part public.participacoes_grupo%rowtype;
  v_grupo public.grupos_whatsapp%rowtype;
  v_resultado jsonb;
  v_confirmacoes jsonb;
begin
  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id;

  if not found or v_op.acao <> 'remover' then
    raise exception 'Operação de remoção não encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_op.aluno_id::text || ':' || v_op.grupo_id::text, 0)
  );

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id
  for update;

  if not found or v_op.acao <> 'remover' then
    raise exception 'Operação de remoção não encontrada.';
  end if;

  if v_op.status <> 'processando'
     or v_op.worker_id is distinct from p_worker_id
     or v_op.lease_token is distinct from p_lease_token
     or v_op.lease_expires_at is null
     or v_op.lease_expires_at <= pg_catalog.now() then
    raise exception 'Lease inválido, expirado ou pertencente a outro worker.';
  end if;

  if p_resultado is null
     or pg_catalog.jsonb_typeof(p_resultado) <> 'object'
     or coalesce((p_resultado->>'membro_ausente_confirmado')::boolean, false) is not true then
    raise exception 'É necessária evidência explícita de ausência do participante no WhatsApp.';
  end if;

  -- O lock aluno/grupo já foi adquirido antes do row-lock da operação.

  if exists (
    select 1
    from public.operacoes_grupo_whatsapp op
    where op.aluno_id = v_op.aluno_id
      and op.grupo_id = v_op.grupo_id
      and op.acao = 'adicionar'
      and op.status in ('pendente','processando','falha','indeterminada')
  ) then
    raise exception 'Existe concessão pendente, em processamento ou indeterminada; remoção bloqueada.';
  end if;

  if exists (
    select 1
    from public.periodos_acesso pa
    where pa.aluno_id = v_op.aluno_id
      and pa.grupo_id = v_op.grupo_id
      and pa.status in ('ativo','agendado')
      and pa.termina_em > pg_catalog.now()
  ) then
    raise exception 'O aluno possui acesso vigente; remoção bloqueada.';
  end if;

  select * into v_part
  from public.participacoes_grupo
  where aluno_id = v_op.aluno_id
    and grupo_id = v_op.grupo_id
  order by created_at desc, id desc
  limit 1
  for update;

  if not found or v_part.status <> 'remocao_pendente' then
    raise exception 'Participação não está aguardando remoção.';
  end if;

  select * into v_grupo
  from public.grupos_whatsapp g
  where g.id = v_op.grupo_id
    and g.ativo = true
    and g.autorizado = true
    and g.disponivel_no_whatsapp = true
    and g.modo_operacao = 'operacao_controlada'
    and right(g.whatsapp_group_id, 5) = '@g.us';

  if not found then
    raise exception 'Grupo inativo, não autorizado, indisponível ou fora do modo controlado.';
  end if;

  update public.participacoes_grupo
  set status = 'removido',
      saiu_em = coalesce(saiu_em, pg_catalog.now())
  where id = v_part.id;

  v_resultado := case
    when pg_catalog.jsonb_typeof(v_op.resultado) = 'object' then v_op.resultado
    else pg_catalog.jsonb_build_object('resultado_anterior', v_op.resultado)
  end;

  v_confirmacoes := case
    when pg_catalog.jsonb_typeof(v_resultado->'confirmacoes') = 'array'
      then v_resultado->'confirmacoes'
    else '[]'::jsonb
  end;

  update public.operacoes_grupo_whatsapp
  set status = 'concluida',
      concluido_em = pg_catalog.now(),
      id_externo = p_id_externo,
      resultado = v_resultado || pg_catalog.jsonb_build_object(
        'confirmacoes',
        v_confirmacoes || pg_catalog.jsonb_build_array(
          pg_catalog.jsonb_build_object(
            'registrada_em', pg_catalog.now(),
            'id_externo', p_id_externo,
            'resultado', p_resultado,
            'participacao_id', v_part.id,
            'status_participacao', 'removido'
          )
        )
      ),
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now(),
      ultimo_erro = null
  where id = v_op.id;

  return true;
end;
$function$;

CREATE OR REPLACE FUNCTION public.finalizar_operacao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_status text, p_erro text, p_resultado jsonb DEFAULT '{}'::jsonb, p_reagendar_em_segundos integer DEFAULT 60)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_atualizadas integer;
  v_erro text;
  v_evento jsonb;
begin
  if p_status not in ('falha','indeterminada') then
    raise exception 'Status final inválido; use falha ou indeterminada.';
  end if;

  if p_status = 'falha'
     and (p_reagendar_em_segundos is null
          or p_reagendar_em_segundos < 0
          or p_reagendar_em_segundos > 86400) then
    raise exception 'Intervalo de reagendamento inválido.';
  end if;

  v_erro := left(coalesce(p_erro, 'Falha sem descrição.'), 2000);

  v_evento := jsonb_build_object(
    'registrada_em', pg_catalog.now(),
    'status', p_status,
    'erro', v_erro,
    'resultado', coalesce(p_resultado, '{}'::jsonb)
  );

  update public.operacoes_grupo_whatsapp
  set status = p_status,
      ultimo_erro = v_erro,
      resultado =
        (case
          when pg_catalog.jsonb_typeof(resultado) = 'object'
            then resultado
          else jsonb_build_object('resultado_anterior', resultado)
        end)
        || jsonb_build_object(
          'finalizacoes',
          (case
            when pg_catalog.jsonb_typeof(resultado->'finalizacoes') = 'array'
              then resultado->'finalizacoes'
            else '[]'::jsonb
          end) || jsonb_build_array(v_evento)
        ),
      agendada_para = case
        when p_status = 'falha'
          then pg_catalog.now() + pg_catalog.make_interval(secs => p_reagendar_em_segundos)
        else agendada_para
      end,
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where id = p_operacao_id
    and status = 'processando'
    and worker_id = p_worker_id
    and lease_token = p_lease_token
    and lease_expires_at > pg_catalog.now();

  get diagnostics v_atualizadas = row_count;

  if v_atualizadas = 0 then
    raise exception 'Lease inválido, expirado ou operação não está em processamento.';
  end if;

  return true;
end;
$function$;

CREATE OR REPLACE FUNCTION public.finalizar_remocao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_status text, p_erro text, p_resultado jsonb DEFAULT '{}'::jsonb, p_reagendar_em_segundos integer DEFAULT 300)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_atualizadas integer;
  v_erro text;
  v_evento jsonb;
begin
  if p_status not in ('falha','indeterminada') then
    raise exception 'Status final inválido; use falha ou indeterminada.';
  end if;
  if p_status = 'falha'
     and (p_reagendar_em_segundos is null
       or p_reagendar_em_segundos < 0
       or p_reagendar_em_segundos > 86400) then
    raise exception 'Intervalo de reagendamento inválido.';
  end if;

  v_erro := left(coalesce(p_erro, 'Falha sem descrição.'), 2000);
  v_evento := pg_catalog.jsonb_build_object(
    'registrada_em', pg_catalog.now(),
    'status', p_status,
    'erro', v_erro,
    'resultado', coalesce(p_resultado, '{}'::jsonb)
  );

  update public.operacoes_grupo_whatsapp
  set status = p_status,
      ultimo_erro = v_erro,
      resultado =
        (case
          when pg_catalog.jsonb_typeof(resultado) = 'object'
            then resultado
          else pg_catalog.jsonb_build_object('resultado_anterior', resultado)
        end)
        || pg_catalog.jsonb_build_object(
          'finalizacoes',
          (case
            when pg_catalog.jsonb_typeof(resultado->'finalizacoes') = 'array'
              then resultado->'finalizacoes'
            else '[]'::jsonb
          end) || pg_catalog.jsonb_build_array(v_evento)
        ),
      agendada_para = case
        when p_status = 'falha'
        then pg_catalog.now()
          + pg_catalog.make_interval(secs => p_reagendar_em_segundos)
        else agendada_para
      end,
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where id = p_operacao_id
    and acao = 'remover'
    and status = 'processando'
    and worker_id = p_worker_id
    and lease_token = p_lease_token
    and lease_expires_at > pg_catalog.now();

  get diagnostics v_atualizadas = row_count;
  if v_atualizadas = 0 then
    raise exception 'Lease inválido, expirado ou operação de remoção não está em processamento.';
  end if;

  return true;
end;
$function$;

CREATE OR REPLACE FUNCTION public.gerar_notificacoes_automaticas()
 RETURNS TABLE(tipo text, quantidade bigint)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_proximos bigint := 0;
  v_vencidos bigint := 0;
  v_remocoes bigint := 0;
begin
  perform public.processar_acessos_vencidos();

  insert into public.notificacoes (
    aluno_id, grupo_id, periodo_acesso_id, tipo, canal,
    status, chave_evento, mensagem, dados, agendada_para
  )
  select
    pa.aluno_id, pa.grupo_id, pa.id,
    'acesso_proximo_vencimento', 'whatsapp', 'pendente',
    'acesso_proximo_vencimento:' || pa.id::text,
    'Olá, ' || a.nome || '! Seu acesso ao grupo ' || g.nome ||
      ' está próximo do vencimento, em ' ||
      pg_catalog.to_char(pa.termina_em at time zone 'America/Recife', 'DD/MM/YYYY') ||
      '. Se desejar continuar, entre em contato para renovar.',
    pg_catalog.jsonb_build_object(
      'termina_em', pa.termina_em,
      'dias_para_vencer', pg_catalog.ceil(
        extract(epoch from (pa.termina_em - pg_catalog.now())) / 86400
      )
    ),
    pg_catalog.now()
  from public.periodos_acesso pa
  join public.alunos a on a.id = pa.aluno_id
  join public.grupos_whatsapp g on g.id = pa.grupo_id
  where pa.status = 'ativo'
    and pa.grupo_id is not null
    and pa.termina_em > pg_catalog.now()
    and pa.termina_em <= pg_catalog.now() + interval '7 days'
  on conflict (chave_evento) do nothing;

  get diagnostics v_proximos = row_count;

  insert into public.notificacoes (
    aluno_id, grupo_id, periodo_acesso_id, tipo, canal,
    status, chave_evento, mensagem, dados, agendada_para
  )
  select
    pa.aluno_id, pa.grupo_id, pa.id,
    'acesso_vencido', 'whatsapp', 'pendente',
    'acesso_vencido:' || pa.id::text,
    'Olá, ' || a.nome || '! Seu período de acesso ao grupo ' || g.nome ||
      ' terminou em ' ||
      pg_catalog.to_char(pa.termina_em at time zone 'America/Recife', 'DD/MM/YYYY') ||
      '. Caso queira continuar, entre em contato para renovar.',
    pg_catalog.jsonb_build_object('termina_em', pa.termina_em),
    pg_catalog.now()
  from public.periodos_acesso pa
  join public.alunos a on a.id = pa.aluno_id
  join public.grupos_whatsapp g on g.id = pa.grupo_id
  where pa.status = 'vencido' and pa.grupo_id is not null
  on conflict (chave_evento) do nothing;

  get diagnostics v_vencidos = row_count;

  insert into public.notificacoes (
    aluno_id, grupo_id, tipo, canal, status,
    chave_evento, mensagem, dados, agendada_para
  )
  select
    pg.aluno_id, pg.grupo_id,
    'remocao_pendente', 'whatsapp', 'pendente',
    'remocao_pendente:' || pg.id::text,
    'A participação de ' || a.nome || ' no grupo ' || g.nome ||
      ' está pendente de remoção por término do acesso.',
    pg_catalog.jsonb_build_object('participacao_id', pg.id),
    pg_catalog.now()
  from public.participacoes_grupo pg
  join public.alunos a on a.id = pg.aluno_id
  join public.grupos_whatsapp g on g.id = pg.grupo_id
  where pg.status = 'remocao_pendente'
  on conflict (chave_evento) do nothing;

  get diagnostics v_remocoes = row_count;

  return query
  select 'acesso_proximo_vencimento'::text, v_proximos
  union all select 'acesso_vencido'::text, v_vencidos
  union all select 'remocao_pendente'::text, v_remocoes;
end;
$function$;

CREATE OR REPLACE FUNCTION public.iniciar_envio_notificacao(p_notificacao_id uuid, p_worker_id uuid, p_lease_token uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare v_atualizadas integer;
begin
  update public.notificacoes
     set envio_iniciado_em=pg_catalog.now(),
         lease_expires_at=pg_catalog.now()+interval '10 minutes',
         updated_at=pg_catalog.now()
   where id=p_notificacao_id and status='processando'
     and worker_id=p_worker_id and lease_token=p_lease_token
     and lease_expires_at>pg_catalog.now() and envio_iniciado_em is null;
  get diagnostics v_atualizadas=row_count;
  return v_atualizadas=1;
end;
$function$;

CREATE OR REPLACE FUNCTION public.marcar_notificacao_com_falha(p_notificacao_id uuid, p_erro text, p_aguardar_segundos integer DEFAULT 300, p_worker_id uuid DEFAULT NULL::uuid, p_lease_token uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare v_atualizadas integer;
begin
  if p_aguardar_segundos is null or p_aguardar_segundos<0 or p_aguardar_segundos>86400 then
    raise exception 'Intervalo de nova tentativa deve estar entre 0 e 86400 segundos.';
  end if;
  update public.notificacoes
     set status='falha',
         ultimo_erro=left(coalesce(nullif(p_erro,''),'Falha sem detalhe informado.'),2000),
         agendada_para=pg_catalog.now()+(p_aguardar_segundos*interval '1 second'),
         worker_id=null,lease_token=null,lease_expires_at=null,
         envio_iniciado_em=null,updated_at=pg_catalog.now()
   where id=p_notificacao_id and status='processando'
     and worker_id=p_worker_id and lease_token=p_lease_token
     and p_worker_id is not null and p_lease_token is not null
     and envio_iniciado_em is null;
  get diagnostics v_atualizadas=row_count;
  return v_atualizadas=1;
end;
$function$;

CREATE OR REPLACE FUNCTION public.marcar_notificacao_enviada(p_notificacao_id uuid, p_id_externo text, p_worker_id uuid DEFAULT NULL::uuid, p_lease_token uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_id_externo text;
  v_atualizadas integer;
begin
  v_id_externo:=nullif(pg_catalog.btrim(p_id_externo),'');
  if v_id_externo is null then
    raise exception 'Identificador externo do envio e obrigatorio.';
  end if;
  update public.notificacoes
     set status='enviada',enviada_em=pg_catalog.now(),id_externo=v_id_externo,
         ultimo_erro=null,worker_id=null,lease_token=null,lease_expires_at=null,
         updated_at=pg_catalog.now()
   where id=p_notificacao_id and status='processando'
     and worker_id=p_worker_id and lease_token=p_lease_token
     and p_worker_id is not null and p_lease_token is not null
     and envio_iniciado_em is not null;
  get diagnostics v_atualizadas=row_count;
  return v_atualizadas=1;
end;
$function$;

CREATE OR REPLACE FUNCTION public.marcar_notificacao_indeterminada(p_notificacao_id uuid, p_erro text, p_worker_id uuid, p_lease_token uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare v_atualizadas integer;
begin
  update public.notificacoes
     set status='resultado_indeterminado',
         ultimo_erro=left(coalesce(nullif(p_erro,''),'Resultado indeterminado; verificar antes de reenviar.'),2000),
         worker_id=null,lease_token=null,lease_expires_at=null,updated_at=pg_catalog.now()
   where id=p_notificacao_id and status='processando'
     and worker_id=p_worker_id and lease_token=p_lease_token
     and p_worker_id is not null and p_lease_token is not null
     and envio_iniciado_em is not null;
  get diagnostics v_atualizadas=row_count;
  return v_atualizadas=1;
end;
$function$;

CREATE OR REPLACE FUNCTION public.processar_acessos_vencidos()
 RETURNS TABLE(periodos_vencidos integer, participacoes_sinalizadas integer)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_operacoes_criadas integer := 0;
begin
  update public.periodos_acesso
     set status = 'vencido'
   where status = 'ativo'
     and termina_em <= pg_catalog.now();

  get diagnostics periodos_vencidos = row_count;

  update public.participacoes_grupo pg
     set status = 'remocao_pendente'
   where pg.status = 'membro'
     and exists (
       select 1
         from public.periodos_acesso pa
        where pa.aluno_id = pg.aluno_id
          and pa.grupo_id = pg.grupo_id
          and pa.status = 'vencido'
          and pa.termina_em <= pg_catalog.now()
     )
     and not exists (
       select 1
         from public.periodos_acesso pa_validos
        where pa_validos.aluno_id = pg.aluno_id
          and pa_validos.grupo_id = pg.grupo_id
          and pa_validos.status in ('ativo', 'agendado')
          and pa_validos.termina_em > pg_catalog.now()
     );

  get diagnostics participacoes_sinalizadas = row_count;

  insert into public.operacoes_grupo_whatsapp (
    pagamento_id,
    matricula_id,
    aluno_id,
    grupo_id,
    acao,
    status,
    agendada_para
  )
  select
    null,
    null,
    pg.aluno_id,
    pg.grupo_id,
    'remover',
    'pendente',
    pg_catalog.now()
  from public.participacoes_grupo pg
  where pg.status = 'remocao_pendente'
    and not exists (
      select 1
      from public.periodos_acesso pa
      where pa.aluno_id = pg.aluno_id
        and pa.grupo_id = pg.grupo_id
        and pa.status in ('ativo','agendado')
        and pa.termina_em > pg_catalog.now()
    )
  on conflict (aluno_id, grupo_id, acao)
    where acao = 'remover'
      and status in ('pendente','processando','falha','indeterminada')
  do nothing;

  get diagnostics v_operacoes_criadas = row_count;

  return next;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reconciliar_inclusao_grupo_whatsapp(p_operacao_id uuid, p_membro_encontrado boolean, p_resultado_consulta jsonb DEFAULT '{}'::jsonb, p_observacao text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_worker uuid := pg_catalog.gen_random_uuid();
  v_token uuid := pg_catalog.gen_random_uuid();
  v_historico jsonb;
  v_evento jsonb;
begin
  if p_membro_encontrado is null
     or p_resultado_consulta is null
     or pg_catalog.jsonb_typeof(p_resultado_consulta) <> 'object'
     or coalesce((p_resultado_consulta->>'consulta_conclusiva')::boolean, false) is not true then
    raise exception 'Informe resultado conclusivo da consulta de participantes.';
  end if;

  select * into v_op from public.operacoes_grupo_whatsapp where id = p_operacao_id;
  if not found or v_op.acao <> 'adicionar' then
    raise exception 'Operacao de inclusao nao encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_op.aluno_id::text || ':' || v_op.grupo_id::text, 0)
  );

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id
  for update;

  if v_op.status <> 'indeterminada' then
    raise exception 'Somente inclusoes indeterminadas podem ser reconciliadas.';
  end if;

  v_historico := case
    when pg_catalog.jsonb_typeof(v_op.resultado->'reconciliacoes') = 'array'
      then v_op.resultado->'reconciliacoes' else '[]'::jsonb
  end;
  v_evento := pg_catalog.jsonb_build_object(
    'registrada_em', pg_catalog.now(),
    'membro_encontrado', p_membro_encontrado,
    'consulta', p_resultado_consulta,
    'observacao', p_observacao
  );

  if p_membro_encontrado then
    update public.operacoes_grupo_whatsapp
    set status = 'processando', worker_id = v_worker, lease_token = v_token,
        lease_expires_at = pg_catalog.now() + interval '2 minutes',
        iniciado_em = pg_catalog.now(),
        resultado = coalesce(v_op.resultado, '{}'::jsonb)
          || pg_catalog.jsonb_build_object(
            'reconciliacoes', v_historico || pg_catalog.jsonb_build_array(v_evento)
          ),
        updated_at = pg_catalog.now()
    where id = v_op.id;

    perform public.confirmar_inclusao_grupo_whatsapp(
      v_op.id, v_worker, v_token, null,
      p_resultado_consulta || pg_catalog.jsonb_build_object(
        'consulta_whatsapp_confirmada', true,
        'membro_encontrado', true,
        'membro_ja_estava_no_grupo', true,
        'reconciliacao', true
      )
    );
    return 'concluida';
  end if;

  update public.operacoes_grupo_whatsapp
  set status = 'falha',
      agendada_para = pg_catalog.now() + interval '5 minutes',
      ultimo_erro = left(coalesce(p_observacao,
        'Reconciliacao conclusiva: participante ausente; operacao liberada para nova tentativa.'), 2000),
      resultado = coalesce(v_op.resultado, '{}'::jsonb)
        || pg_catalog.jsonb_build_object(
          'reconciliacoes', v_historico || pg_catalog.jsonb_build_array(v_evento)
        ),
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now()
  where id = v_op.id;

  return 'falha';
end;
$function$;

CREATE OR REPLACE FUNCTION public.reconciliar_operacao_grupo_whatsapp(p_operacao_id uuid, p_membro_encontrado boolean, p_resultado_consulta jsonb DEFAULT '{}'::jsonb, p_observacao text DEFAULT NULL::text)
 RETURNS TABLE(operacao_id uuid, status_final text, participacao_id uuid, periodo_acesso_id uuid, inicio_em timestamp with time zone, termina_em timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_worker uuid := pg_catalog.gen_random_uuid();
  v_token uuid := pg_catalog.gen_random_uuid();
  v_confirmacao record;
  v_historico jsonb;
  v_evento jsonb;
  v_resultado jsonb;
begin
  if p_membro_encontrado is null then
    raise exception 'Informe explicitamente se o aluno foi encontrado no grupo.';
  end if;

  if p_resultado_consulta is null then
    raise exception 'O resultado da consulta deve ser um JSON válido.';
  end if;

  select * into v_op
  from public.operacoes_grupo_whatsapp o
  where o.id = p_operacao_id
  for update;

  if not found then
    raise exception 'Operação não encontrada.';
  end if;

  if v_op.status <> 'indeterminada' or v_op.acao <> 'adicionar' then
    raise exception 'Somente operações de inclusão indeterminadas podem ser reconciliadas.';
  end if;

  v_historico := case
    when pg_catalog.jsonb_typeof(v_op.resultado->'reconciliacoes') = 'array'
      then v_op.resultado->'reconciliacoes'
    else '[]'::jsonb
  end;

  v_evento := pg_catalog.jsonb_build_object(
    'registrada_em', pg_catalog.now(),
    'membro_encontrado', p_membro_encontrado,
    'consulta', p_resultado_consulta,
    'observacao', p_observacao
  );

  v_resultado := coalesce(v_op.resultado, '{}'::jsonb)
    || pg_catalog.jsonb_build_object(
      'reconciliacoes', v_historico || pg_catalog.jsonb_build_array(v_evento)
    );

  if p_membro_encontrado = false then
    update public.operacoes_grupo_whatsapp o
    set status = 'pendente',
        agendada_para = pg_catalog.now(),
        ultimo_erro = left(coalesce(p_observacao,
          'Reconciliação: aluno não encontrado no grupo; operação liberada para avaliação.'), 2000),
        resultado = v_resultado,
        updated_at = pg_catalog.now()
    where o.id = v_op.id;

    return query select v_op.id, 'pendente'::text,
      null::uuid, null::uuid, null::timestamptz, null::timestamptz;
    return;
  end if;

  -- A consulta externa confirmou que o aluno já está no grupo.
  -- Registra a auditoria sem descartar o resultado original e reutiliza a confirmação transacional.
  update public.operacoes_grupo_whatsapp o
  set status = 'processando',
      worker_id = v_worker,
      lease_token = v_token,
      lease_expires_at = pg_catalog.now() + interval '2 minutes',
      iniciado_em = pg_catalog.now(),
      resultado = v_resultado,
      ultimo_erro = null,
      updated_at = pg_catalog.now()
  where o.id = v_op.id;

  select * into v_confirmacao
  from public.confirmar_inclusao_grupo_whatsapp(
    v_op.id,
    v_worker,
    v_token,
    null,
    v_resultado || pg_catalog.jsonb_build_object(
      'reconciliacao', true,
      'membro_encontrado', true
    )
  );

  return query select v_op.id, 'concluida'::text,
    v_confirmacao.participacao_id,
    v_confirmacao.periodo_acesso_id,
    v_confirmacao.inicio_em,
    v_confirmacao.termina_em;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reconciliar_remocao_grupo_whatsapp(p_operacao_id uuid, p_membro_encontrado boolean, p_resultado_consulta jsonb DEFAULT '{}'::jsonb, p_observacao text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_worker uuid := pg_catalog.gen_random_uuid();
  v_token uuid := pg_catalog.gen_random_uuid();
  v_bloqueio_concessao boolean;
  v_acesso_vigente boolean;
  v_resultado jsonb;
  v_historico jsonb;
  v_evento jsonb;
begin
  if p_membro_encontrado is null then
    raise exception 'Informe explicitamente se o aluno foi encontrado no grupo.';
  end if;
  if p_resultado_consulta is null
     or pg_catalog.jsonb_typeof(p_resultado_consulta) <> 'object'
     or coalesce((p_resultado_consulta->>'consulta_conclusiva')::boolean, false) is not true then
    raise exception 'A reconciliacao exige uma consulta conclusiva de participantes.';
  end if;

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id;

  if not found or v_op.acao <> 'remover' then
    raise exception 'Operação de remoção não encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_op.aluno_id::text || ':' || v_op.grupo_id::text, 0)
  );

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id
  for update;

  if not found or v_op.acao <> 'remover' or v_op.status <> 'indeterminada' then
    raise exception 'Somente operações de remoção indeterminadas podem ser reconciliadas.';
  end if;

  v_resultado := case
    when pg_catalog.jsonb_typeof(v_op.resultado) = 'object' then v_op.resultado
    else pg_catalog.jsonb_build_object('resultado_anterior', v_op.resultado)
  end;
  v_historico := case
    when pg_catalog.jsonb_typeof(v_resultado->'reconciliacoes') = 'array'
      then v_resultado->'reconciliacoes'
    else '[]'::jsonb
  end;
  v_evento := pg_catalog.jsonb_build_object(
    'registrada_em', pg_catalog.now(),
    'membro_encontrado', p_membro_encontrado,
    'consulta', p_resultado_consulta,
    'observacao', p_observacao
  );
  v_resultado := v_resultado || pg_catalog.jsonb_build_object(
    'reconciliacoes', v_historico || pg_catalog.jsonb_build_array(v_evento)
  );

  select exists (
    select 1 from public.periodos_acesso pa
    where pa.aluno_id = v_op.aluno_id
      and pa.grupo_id = v_op.grupo_id
      and pa.status in ('ativo','agendado')
      and pa.termina_em > pg_catalog.now()
  ) into v_acesso_vigente;

  select exists (
    select 1 from public.operacoes_grupo_whatsapp addop
    where addop.aluno_id = v_op.aluno_id
      and addop.grupo_id = v_op.grupo_id
      and addop.acao = 'adicionar'
      and addop.status in ('pendente','processando','falha','indeterminada')
  ) into v_bloqueio_concessao;

  if v_acesso_vigente or v_bloqueio_concessao then
    update public.operacoes_grupo_whatsapp
    set status = 'cancelada',
        ultimo_erro = left(coalesce(p_observacao,
          'Remoção cancelada durante reconciliação: existe acesso ou concessão pendente.'), 2000),
        resultado = v_resultado,
        worker_id = null,
        lease_token = null,
        lease_expires_at = null,
        updated_at = pg_catalog.now()
    where id = v_op.id;

    update public.participacoes_grupo
    set status = case
          when p_membro_encontrado then 'membro'
          else 'pendente'
        end,
        saiu_em = case
          when p_membro_encontrado then null
          else coalesce(saiu_em, pg_catalog.now())
        end
    where id = (
      select part.id
      from public.participacoes_grupo part
      where part.aluno_id = v_op.aluno_id
        and part.grupo_id = v_op.grupo_id
      order by part.created_at desc, part.id desc
      limit 1
    )
      and status = 'remocao_pendente';

    return 'cancelada';
  end if;

  if p_membro_encontrado then
    update public.operacoes_grupo_whatsapp
    set status = 'pendente',
        agendada_para = pg_catalog.now(),
        ultimo_erro = left(coalesce(p_observacao,
          'Reconciliação: participante ainda está no grupo; remoção pode ser tentada novamente.'), 2000),
        resultado = v_resultado,
        worker_id = null,
        lease_token = null,
        lease_expires_at = null,
        updated_at = pg_catalog.now()
    where id = v_op.id;
    return 'pendente';
  end if;

  update public.operacoes_grupo_whatsapp
  set status = 'processando',
      worker_id = v_worker,
      lease_token = v_token,
      lease_expires_at = pg_catalog.now() + interval '2 minutes',
      iniciado_em = pg_catalog.now(),
      resultado = v_resultado,
      ultimo_erro = null,
      updated_at = pg_catalog.now()
  where id = v_op.id;

  perform public.confirmar_remocao_grupo_whatsapp(
    v_op.id, v_worker, v_token, null,
    v_resultado || pg_catalog.jsonb_build_object(
      'membro_ausente_confirmado', true,
      'reconciliacao', true
    )
  );

  return 'concluida';
end;
$function$;

CREATE OR REPLACE FUNCTION public.registrar_compra_curso(p_aluno_id uuid, p_produto_id uuid, p_provedor text, p_referencia_externa text, p_status_pagamento text DEFAULT 'aprovado'::text, p_comprado_em timestamp with time zone DEFAULT NULL::timestamp with time zone, p_pago_em timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS TABLE(pagamento_id uuid, matricula_id uuid, curso_id uuid, turma_id uuid, duracao_dias integer, status_pagamento text, status_matricula text, operacoes_criadas integer)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_curso_id uuid;
  v_turma_id uuid;
  v_preco numeric;
  v_duracao integer;
  v_fuso text;
  v_comprado_em timestamptz;
  v_pago_em timestamptz;
  v_matricula_id uuid;
  v_pagamento_id uuid;
  v_status_matricula text;
  v_operacoes integer := 0;
begin
  if p_status_pagamento not in ('pendente','aprovado') then
    raise exception 'Status de pagamento inválido para compra de curso.';
  end if;
  if p_provedor not in ('manual','mercado_pago','hotmart','outro') then
    raise exception 'Provedor de pagamento inválido.';
  end if;
  if nullif(btrim(p_referencia_externa), '') is null then
    raise exception 'A referência externa é obrigatória para evitar compras duplicadas.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_provedor || ':' || p_referencia_externa, 0)
  );

  if not exists (select 1 from public.alunos a where a.id = p_aluno_id) then
    raise exception 'Aluno não encontrado.';
  end if;

  select pr.curso_id, pr.turma_id, pr.preco, pr.duracao_dias
    into v_curso_id, v_turma_id, v_preco, v_duracao
  from public.produtos pr
  where pr.id = p_produto_id and pr.tipo = 'periodo_acesso' and pr.ativo = true;

  if not found or v_curso_id is null or v_turma_id is null
     or v_duracao is null or v_duracao <= 0 then
    raise exception 'Produto inválido: deve identificar curso, turma e duração positiva.';
  end if;

  select t.fuso_horario into v_fuso
  from public.turmas t where t.id = v_turma_id and t.curso_id = v_curso_id;
  if not found then
    raise exception 'A turma configurada no produto não pertence ao curso informado.';
  end if;
  if not exists (select 1 from pg_catalog.pg_timezone_names z where z.name = v_fuso) then
    raise exception 'Fuso horário inválido configurado na turma: %', v_fuso;
  end if;

  if exists (
    select 1 from public.pagamentos pg
    where pg.provedor = p_provedor and pg.referencia_externa = p_referencia_externa
  ) then
    raise exception 'Já existe um pagamento com este provedor e referência externa.';
  end if;

  v_comprado_em := coalesce(p_comprado_em, pg_catalog.now());
  v_pago_em := case when p_status_pagamento = 'aprovado'
    then coalesce(p_pago_em, pg_catalog.now()) else null end;

  insert into public.matriculas (
    aluno_id, curso_id, turma_id, produto_id, status, data_matricula, observacoes
  )
  values (
    p_aluno_id, v_curso_id, v_turma_id, p_produto_id, 'solicitada',
    (v_comprado_em at time zone v_fuso)::date,
    'Matrícula gerada automaticamente a partir de uma compra na plataforma de cursos.'
  )
  returning id into v_matricula_id;

  insert into public.pagamentos (
    aluno_id, produto_id, matricula_id, valor, moeda, status, provedor,
    referencia_externa, comprado_em, pago_em, duracao_dias_contratada
  )
  values (
    p_aluno_id, p_produto_id, v_matricula_id, v_preco, 'BRL',
    p_status_pagamento, p_provedor, p_referencia_externa,
    v_comprado_em, v_pago_em, v_duracao
  )
  returning id into v_pagamento_id;

  select m.status into v_status_matricula
  from public.matriculas m where m.id = v_matricula_id;
  select count(*)::integer into v_operacoes
  from public.operacoes_grupo_whatsapp o where o.pagamento_id = v_pagamento_id;

  return query select v_pagamento_id, v_matricula_id, v_curso_id, v_turma_id,
    v_duracao, p_status_pagamento, v_status_matricula, v_operacoes;
end;
$function$;

CREATE OR REPLACE FUNCTION public.registrar_renovacao_acesso(p_aluno_id uuid, p_grupo_id uuid, p_produto_id uuid, p_provedor text, p_referencia_externa text, p_status_pagamento text DEFAULT 'aprovado'::text)
 RETURNS TABLE(pagamento_id uuid, periodo_acesso_id uuid, inicio_em timestamp with time zone, termina_em timestamp with time zone, status_periodo text, status_participacao text)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_preco numeric;
  v_duracao integer;
  v_pagamento_id uuid;
  v_periodo_id uuid;
  v_inicio timestamptz;
  v_termina timestamptz;
  v_predecessor_id uuid;
  v_status_periodo text;
  v_status_participacao text;
  v_participacao_id uuid;
begin
  if p_status_pagamento is distinct from 'aprovado' then
    raise exception 'Status de pagamento inválido para esta operação.';
  end if;
  if p_provedor not in ('manual', 'mercado_pago', 'hotmart', 'outro') then
    raise exception 'Provedor de pagamento inválido.';
  end if;
  if nullif(btrim(p_referencia_externa), '') is null then
    raise exception 'A referência externa é obrigatória para evitar duplicidade.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_aluno_id::text || ':' || p_grupo_id::text, 0)
  );

  if not exists (select 1 from public.alunos a where a.id = p_aluno_id) then
    raise exception 'Aluno não encontrado.';
  end if;
  if not exists (
    select 1 from public.grupos_whatsapp g
    where g.id = p_grupo_id and g.ativo = true
  ) then
    raise exception 'Grupo não encontrado ou inativo.';
  end if;

  select pr.preco, pr.duracao_dias
    into v_preco, v_duracao
  from public.produtos pr
  where pr.id = p_produto_id
    and pr.tipo = 'periodo_acesso'
    and pr.ativo = true;

  if not found or v_duracao is null or v_duracao <= 0 then
    raise exception 'Produto de período de acesso inválido, inativo ou sem duração configurada.';
  end if;

  if exists (
    select 1 from public.pagamentos pg
    where pg.provedor = p_provedor
      and pg.referencia_externa = p_referencia_externa
  ) then
    raise exception 'Já existe um pagamento com este provedor e referência externa.';
  end if;

  insert into public.pagamentos (
    aluno_id, produto_id, matricula_id, valor, moeda,
    status, provedor, referencia_externa, pago_em,
    duracao_dias_contratada
  )
  values (
    p_aluno_id, p_produto_id, null, v_preco, 'BRL',
    p_status_pagamento, p_provedor, p_referencia_externa,
    pg_catalog.now(), v_duracao
  )
  returning id into v_pagamento_id;

  select pa.id, pa.termina_em
    into v_predecessor_id, v_inicio
  from public.periodos_acesso pa
  where pa.aluno_id = p_aluno_id
    and pa.grupo_id = p_grupo_id
    and pa.status in ('ativo', 'agendado')
    and pa.termina_em > pg_catalog.now()
  order by pa.termina_em desc, pa.created_at desc
  limit 1
  for update;

  if v_inicio is null or v_inicio < pg_catalog.now() then
    v_inicio := pg_catalog.now();
    v_predecessor_id := null;
  end if;

  v_termina := v_inicio + pg_catalog.make_interval(days => v_duracao);
  v_status_periodo := case
    when v_inicio > pg_catalog.now() then 'agendado'
    else 'ativo'
  end;

  insert into public.periodos_acesso (
    aluno_id, matricula_id, grupo_id, pagamento_id,
    inicio_em, termina_em, status, renovado_de
  )
  values (
    p_aluno_id, null, p_grupo_id, v_pagamento_id,
    v_inicio, v_termina, v_status_periodo, v_predecessor_id
  )
  returning id into v_periodo_id;

  select pg.id, pg.status
    into v_participacao_id, v_status_participacao
  from public.participacoes_grupo pg
  where pg.aluno_id = p_aluno_id
    and pg.grupo_id = p_grupo_id
  order by pg.created_at desc
  limit 1
  for update;

  if v_participacao_id is null then
    insert into public.participacoes_grupo (aluno_id, grupo_id, status)
    values (p_aluno_id, p_grupo_id, 'pendente')
    returning id, status into v_participacao_id, v_status_participacao;
  elsif v_status_participacao in ('removido', 'remocao_pendente') then
    update public.participacoes_grupo
       set status = 'pendente', saiu_em = null
     where id = v_participacao_id
    returning id, status into v_participacao_id, v_status_participacao;
  end if;

  if v_status_participacao = 'pendente' then
    insert into public.operacoes_grupo_whatsapp (
      pagamento_id, matricula_id, aluno_id, grupo_id, acao, status
    )
    select v_pagamento_id, null, p_aluno_id, p_grupo_id, 'adicionar', 'pendente'
    where exists (
      select 1 from public.grupos_whatsapp g
      where g.id = p_grupo_id
        and g.ativo = true
        and g.autorizado = true
        and g.disponivel_no_whatsapp = true
        and g.modo_operacao = 'operacao_controlada'
        and nullif(btrim(g.whatsapp_group_id), '') is not null
    )
    on conflict (pagamento_id, grupo_id, acao) do nothing;
  end if;

  return query
  select v_pagamento_id, v_periodo_id, v_inicio, v_termina,
         v_status_periodo, v_status_participacao;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reivindicar_inclusao_especifica_grupo_whatsapp(p_worker_id uuid, p_operacao_id uuid, p_lease_segundos integer DEFAULT 240)
 RETURNS TABLE(operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, pagamento_id uuid, matricula_id uuid, aluno_id uuid, aluno_telefone text, grupo_id uuid, grupo_jid text, comprado_em timestamp with time zone, duracao_dias integer, turma_inicio_em timestamp with time zone, fuso_horario text, tipo_concessao text, periodo_origem_id uuid, periodo_base_id uuid)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_aluno_id uuid;
  v_grupo_id uuid;
begin
  if p_worker_id is null or p_operacao_id is null then
    raise exception 'Worker e operacao sao obrigatorios.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  select o.aluno_id, o.grupo_id into v_aluno_id, v_grupo_id
  from public.operacoes_grupo_whatsapp o
  where o.id = p_operacao_id and o.acao = 'adicionar';

  if not found then
    raise exception 'Operacao de inclusao nao encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_aluno_id::text || ':' || v_grupo_id::text, 0)
  );

  update public.operacoes_grupo_whatsapp o
  set status = 'indeterminada',
      ultimo_erro = 'Lease expirado; reconciliacao externa obrigatoria antes de nova tentativa.',
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.id = p_operacao_id and o.acao = 'adicionar'
    and o.status = 'processando'
    and (o.lease_expires_at is null or o.lease_expires_at <= pg_catalog.now());

  return query
  with candidato as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join public.alunos a on a.id = o.aluno_id
      and nullif(pg_catalog.btrim(a.telefone), '') is not null
    join public.grupos_whatsapp g on g.id = o.grupo_id
      and g.ativo = true and g.autorizado = true
      and g.disponivel_no_whatsapp = true
      and g.modo_operacao = 'operacao_controlada'
      and right(g.whatsapp_group_id, 5) = '@g.us'
    where o.id = p_operacao_id and o.acao = 'adicionar'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
      and (
        (o.tipo_concessao = 'primeira_concessao'
          and o.pagamento_id is not null and o.matricula_id is not null
          and exists (
            select 1 from public.pagamentos pg
            join public.matriculas m on m.id = o.matricula_id
            join public.produtos pr on pr.id = coalesce(pg.produto_id, m.produto_id)
            join public.turmas t on t.id = m.turma_id
            join pg_catalog.pg_timezone_names tz on tz.name = t.fuso_horario
            join public.turmas_grupos_whatsapp tg on tg.turma_id = m.turma_id
              and tg.grupo_whatsapp_id = o.grupo_id and tg.ativo = true
            where pg.id = o.pagamento_id and pg.aluno_id = o.aluno_id
              and pg.matricula_id = o.matricula_id and pg.status = 'aprovado'
              and coalesce(pg.duracao_dias_contratada, pr.duracao_dias, 0) > 0
              and m.aluno_id = o.aluno_id and m.status = 'ativa'
              and t.inicio_em is not null
              and (
                ((t.inicio_em at time zone t.fuso_horario)
                  + pg_catalog.make_interval(days => coalesce(pg.duracao_dias_contratada, pr.duracao_dias)))
                at time zone t.fuso_horario
              ) > pg_catalog.now()
          ))
        or
        (o.tipo_concessao = 'renovacao'
          and o.pagamento_id is not null and o.matricula_id is null
          and o.periodo_base_id is not null
          and exists (
            select 1 from public.pagamentos pg
            join public.produtos pr on pr.id = pg.produto_id and pr.tipo = 'periodo_acesso'
            join public.periodos_acesso pa on pa.id = o.periodo_base_id
              and pa.aluno_id = o.aluno_id and pa.grupo_id = o.grupo_id
            where pg.id = o.pagamento_id and pg.aluno_id = o.aluno_id
              and pg.status = 'aprovado' and coalesce(pg.duracao_dias_contratada, pr.duracao_dias) > 0
              and pa.status in ('ativo','agendado') and pa.termina_em > pg_catalog.now()
          ))
        or
        (o.tipo_concessao = 'reinsercao'
          and o.pagamento_id is null and o.matricula_id is null
          and o.periodo_origem_id is not null
          and exists (
            select 1 from public.periodos_acesso pa
            where pa.id = o.periodo_origem_id and pa.aluno_id = o.aluno_id
              and pa.grupo_id = o.grupo_id and pa.status in ('ativo','agendado')
              and pa.termina_em > pg_catalog.now()
          ))
      )
      and not exists (
        select 1
        from public.operacoes_grupo_whatsapp rem
        where rem.aluno_id = o.aluno_id
          and rem.grupo_id = o.grupo_id
          and rem.acao = 'remover'
          and rem.status in ('processando','indeterminada')
      )
    for update of o skip locked
  ),
  atualizada as (
    update public.operacoes_grupo_whatsapp o
    set status = 'processando',
        tentativas = o.tentativas + 1,
        worker_id = p_worker_id,
        lease_token = pg_catalog.gen_random_uuid(),
        lease_expires_at = pg_catalog.now() + pg_catalog.make_interval(secs => p_lease_segundos),
        iniciado_em = pg_catalog.now(), updated_at = pg_catalog.now(), ultimo_erro = null
    from candidato c where o.id = c.id
    returning o.*
  )
  select a.id, a.lease_token, a.lease_expires_at,
    a.pagamento_id, a.matricula_id, a.aluno_id, al.telefone,
    a.grupo_id, g.whatsapp_group_id, pg.comprado_em,
    coalesce(pg.duracao_dias_contratada, pr.duracao_dias),
    t.inicio_em, coalesce(t.fuso_horario, 'America/Recife'),
    a.tipo_concessao, a.periodo_origem_id, a.periodo_base_id
  from atualizada a
  join public.alunos al on al.id = a.aluno_id
  join public.grupos_whatsapp g on g.id = a.grupo_id
  left join public.pagamentos pg on pg.id = a.pagamento_id
  left join public.matriculas m on m.id = a.matricula_id
  left join public.produtos pr on pr.id = coalesce(pg.produto_id, m.produto_id)
  left join public.turmas t on t.id = m.turma_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reivindicar_notificacoes(p_limite integer DEFAULT 10, p_worker_id uuid DEFAULT NULL::uuid, p_lease_segundos integer DEFAULT 600)
 RETURNS TABLE(notificacao_id uuid, aluno_id uuid, aluno_nome text, telefone text, grupo_id uuid, grupo_nome text, tipo text, mensagem text, tentativas integer, worker_id uuid, lease_token uuid, lease_expires_at timestamp with time zone)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if p_limite is null or p_limite < 1 or p_limite > 100 then
    raise exception 'O limite deve ser de 1 a 100.';
  end if;
  if p_worker_id is null then raise exception 'p_worker_id e obrigatorio.'; end if;
  if p_lease_segundos is null or p_lease_segundos < 60 or p_lease_segundos > 3600 then
    raise exception 'Lease deve ser de 60 a 3600 segundos.';
  end if;

  update public.notificacoes n
     set status = case when n.envio_iniciado_em is null then 'falha' else 'resultado_indeterminado' end,
         ultimo_erro = case
           when n.envio_iniciado_em is null then 'Lease expirado antes do inicio do envio; liberada para nova tentativa.'
           else 'Lease expirado apos inicio do envio; verificar no WhatsApp antes de reenviar.'
         end,
         agendada_para = case when n.envio_iniciado_em is null
           then pg_catalog.now() + interval '60 seconds' else n.agendada_para end,
         worker_id = null, lease_token = null, lease_expires_at = null,
         updated_at = pg_catalog.now()
   where n.status = 'processando'
     and ((n.lease_expires_at is not null and n.lease_expires_at <= pg_catalog.now())
       or (n.lease_expires_at is null and n.updated_at < pg_catalog.now() - interval '15 minutes'));

  return query
  with selecionadas as (
    select n.id
    from public.notificacoes n
    where n.status in ('pendente','falha')
      and n.canal = 'whatsapp'
      and n.tipo in ('acesso_proximo_vencimento','acesso_vencido','renovacao_confirmada','mensagem_manual')
      and n.agendada_para <= pg_catalog.now()
      and n.tentativas < 5
    order by n.agendada_para,n.created_at
    for update skip locked
    limit p_limite
  ),
  atualizadas as (
    update public.notificacoes n
       set status='processando', tentativas=n.tentativas+1, ultimo_erro=null,
           worker_id=p_worker_id, lease_token=gen_random_uuid(),
           lease_expires_at=pg_catalog.now() + (p_lease_segundos * interval '1 second'),
           envio_iniciado_em=null, updated_at=pg_catalog.now()
      from selecionadas s where n.id=s.id
    returning n.id,n.aluno_id,n.grupo_id,n.tipo,n.mensagem,n.tentativas,
              n.worker_id,n.lease_token,n.lease_expires_at
  )
  select u.id,u.aluno_id,a.nome,a.telefone,u.grupo_id,g.nome,u.tipo,u.mensagem,
         u.tentativas,u.worker_id,u.lease_token,u.lease_expires_at
  from atualizadas u
  join public.alunos a on a.id=u.aluno_id
  left join public.grupos_whatsapp g on g.id=u.grupo_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reivindicar_operacoes_grupo_whatsapp(p_worker_id uuid, p_limite integer DEFAULT 5, p_lease_segundos integer DEFAULT 120)
 RETURNS TABLE(operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, pagamento_id uuid, matricula_id uuid, aluno_id uuid, aluno_telefone text, grupo_id uuid, grupo_jid text, comprado_em timestamp with time zone, duracao_dias integer, turma_inicio_em timestamp with time zone, fuso_horario text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if p_worker_id is null then raise exception 'worker_id é obrigatório.'; end if;
  if p_limite is null or p_limite < 1 or p_limite > 50 then
    raise exception 'Limite deve estar entre 1 e 50.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  update public.operacoes_grupo_whatsapp as op
  set status = 'indeterminada',
      ultimo_erro = 'Lease expirado; resultado externo precisa ser reconciliado antes de nova tentativa.',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where op.acao = 'adicionar'
    and op.status = 'processando'
    and op.lease_expires_at <= pg_catalog.now();

  return query
  with candidatos as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join public.pagamentos pg
      on pg.id = o.pagamento_id
     and pg.status = 'aprovado'
     and pg.duracao_dias_contratada > 0
    join public.matriculas m
      on m.id = o.matricula_id
     and m.aluno_id = o.aluno_id
     and m.status = 'ativa'
    join public.alunos al
      on al.id = o.aluno_id
     and nullif(btrim(al.telefone), '') is not null
    join public.grupos_whatsapp g
      on g.id = o.grupo_id
     and g.ativo = true
     and g.autorizado = true
     and g.disponivel_no_whatsapp = true
     and g.modo_operacao = 'operacao_controlada'
     and right(g.whatsapp_group_id, 5) = '@g.us'
    where o.acao = 'adicionar'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
    order by o.agendada_para, o.created_at
    for update of o skip locked
    limit p_limite
  ),
  atualizadas as (
    update public.operacoes_grupo_whatsapp o
    set status = 'processando',
        tentativas = o.tentativas + 1,
        worker_id = p_worker_id,
        lease_token = pg_catalog.gen_random_uuid(),
        lease_expires_at = pg_catalog.now()
          + pg_catalog.make_interval(secs => p_lease_segundos),
        iniciado_em = pg_catalog.now(),
        updated_at = pg_catalog.now(),
        ultimo_erro = null
    from candidatos c
    where o.id = c.id
    returning o.*
  )
  select
    a.id,
    a.lease_token,
    a.lease_expires_at,
    a.pagamento_id,
    a.matricula_id,
    a.aluno_id,
    al.telefone,
    a.grupo_id,
    g.whatsapp_group_id,
    pg.comprado_em,
    pg.duracao_dias_contratada,
    t.inicio_em,
    t.fuso_horario
  from atualizadas a
  join public.alunos al on al.id = a.aluno_id
  join public.grupos_whatsapp g on g.id = a.grupo_id
  join public.pagamentos pg on pg.id = a.pagamento_id
  join public.matriculas m on m.id = a.matricula_id
  join public.turmas t on t.id = m.turma_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reivindicar_remocao_especifica_grupo_whatsapp(p_worker_id uuid, p_operacao_id uuid, p_lease_segundos integer DEFAULT 180)
 RETURNS TABLE(operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, participacao_id uuid, aluno_id uuid, aluno_telefone text, grupo_id uuid, grupo_jid text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_aluno_id uuid;
  v_grupo_id uuid;
begin
  if p_worker_id is null or p_operacao_id is null then
    raise exception 'Worker e operação são obrigatórios.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  -- Obtém a chave lógica sem bloquear a linha; depois serializa aluno/grupo.
  select o.aluno_id, o.grupo_id
  into v_aluno_id, v_grupo_id
  from public.operacoes_grupo_whatsapp o
  where o.id = p_operacao_id and o.acao = 'remover';

  if not found then
    raise exception 'Operação de remoção não encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_aluno_id::text || ':' || v_grupo_id::text, 0)
  );

  update public.operacoes_grupo_whatsapp o
  set status = 'indeterminada',
      ultimo_erro = 'Lease expirado; resultado externo precisa ser reconciliado.',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.id = p_operacao_id
    and o.acao = 'remover'
    and o.status = 'processando'
    and (o.lease_expires_at is null or o.lease_expires_at <= pg_catalog.now());

  return query
  with candidato as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join lateral (
      select part.id, part.status
      from public.participacoes_grupo part
      where part.aluno_id = o.aluno_id
        and part.grupo_id = o.grupo_id
      order by part.created_at desc, part.id desc
      limit 1
    ) part on part.status = 'remocao_pendente'
    join public.alunos a
      on a.id = o.aluno_id
     and nullif(pg_catalog.btrim(a.telefone), '') is not null
    join public.grupos_whatsapp g
      on g.id = o.grupo_id
     and g.ativo = true
     and g.autorizado = true
     and g.disponivel_no_whatsapp = true
     and g.modo_operacao = 'operacao_controlada'
     and right(g.whatsapp_group_id, 5) = '@g.us'
    where o.id = p_operacao_id
      and o.acao = 'remover'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
      and not exists (
        select 1 from public.periodos_acesso pa
        where pa.aluno_id = o.aluno_id
          and pa.grupo_id = o.grupo_id
          and pa.status in ('ativo','agendado')
          and pa.termina_em > pg_catalog.now()
      )
      and not exists (
        select 1 from public.operacoes_grupo_whatsapp addop
        where addop.aluno_id = o.aluno_id
          and addop.grupo_id = o.grupo_id
          and addop.acao = 'adicionar'
          and addop.status in ('pendente','processando','falha','indeterminada')
      )
    for update of o skip locked
  ),
  atualizada as (
    update public.operacoes_grupo_whatsapp o
    set status = 'processando',
        tentativas = o.tentativas + 1,
        worker_id = p_worker_id,
        lease_token = pg_catalog.gen_random_uuid(),
        lease_expires_at = pg_catalog.now() + pg_catalog.make_interval(secs => p_lease_segundos),
        iniciado_em = pg_catalog.now(),
        updated_at = pg_catalog.now(),
        ultimo_erro = null
    from candidato c
    where o.id = c.id
    returning o.*
  )
  select u.id, u.lease_token, u.lease_expires_at,
    part.id, a.id, a.telefone, g.id, g.whatsapp_group_id
  from atualizada u
  join lateral (
    select part.id
    from public.participacoes_grupo part
    where part.aluno_id = u.aluno_id
      and part.grupo_id = u.grupo_id
    order by part.created_at desc, part.id desc
    limit 1
  ) part on true
  join public.alunos a on a.id = u.aluno_id
  join public.grupos_whatsapp g on g.id = u.grupo_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reivindicar_remocoes_grupo_whatsapp(p_worker_id uuid, p_limite integer DEFAULT 5, p_lease_segundos integer DEFAULT 120)
 RETURNS TABLE(operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, participacao_id uuid, aluno_id uuid, aluno_telefone text, grupo_id uuid, grupo_jid text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if p_worker_id is null then
    raise exception 'worker_id é obrigatório.';
  end if;
  if p_limite is null or p_limite < 1 or p_limite > 50 then
    raise exception 'Limite deve estar entre 1 e 50.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  update public.operacoes_grupo_whatsapp o
  set status = 'indeterminada',
      ultimo_erro = 'Lease de remoção expirado; consulte os participantes antes de reconciliar.',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.acao = 'remover'
    and o.status = 'processando'
    and o.lease_expires_at <= pg_catalog.now();

  return query
  with candidatos as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join public.participacoes_grupo pg
      on pg.aluno_id = o.aluno_id
     and pg.grupo_id = o.grupo_id
     and pg.status = 'remocao_pendente'
    join public.alunos a
      on a.id = o.aluno_id
     and nullif(btrim(a.telefone), '') is not null
    join public.grupos_whatsapp g
      on g.id = o.grupo_id
     and g.ativo = true
     and g.autorizado = true
     and g.disponivel_no_whatsapp = true
     and g.modo_operacao = 'operacao_controlada'
     and right(g.whatsapp_group_id, 5) = '@g.us'
    where o.acao = 'remover'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
      and not exists (
        select 1
        from public.periodos_acesso pa
        where pa.aluno_id = o.aluno_id
          and pa.grupo_id = o.grupo_id
          and pa.status in ('ativo','agendado')
          and pa.termina_em > pg_catalog.now()
      )
    order by o.agendada_para, o.created_at
    for update of o skip locked
    limit p_limite
  ),
  atualizadas as (
    update public.operacoes_grupo_whatsapp o
    set status = 'processando',
        tentativas = o.tentativas + 1,
        worker_id = p_worker_id,
        lease_token = pg_catalog.gen_random_uuid(),
        lease_expires_at = pg_catalog.now()
          + pg_catalog.make_interval(secs => p_lease_segundos),
        iniciado_em = pg_catalog.now(),
        updated_at = pg_catalog.now(),
        ultimo_erro = null
    from candidatos c
    where o.id = c.id
    returning o.*
  )
  select
    a.id,
    a.lease_token,
    a.lease_expires_at,
    pg.id,
    al.id,
    al.telefone,
    g.id,
    g.whatsapp_group_id
  from atualizadas a
  join public.participacoes_grupo pg
    on pg.aluno_id = a.aluno_id
   and pg.grupo_id = a.grupo_id
  join public.alunos al on al.id = a.aluno_id
  join public.grupos_whatsapp g on g.id = a.grupo_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.solicitar_reinsercao_grupo_whatsapp(p_aluno_id uuid, p_grupo_id uuid, p_periodo_origem_id uuid, p_chave_idempotencia uuid)
 RETURNS TABLE(operacao_id uuid, status text, periodo_origem_id uuid)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_periodo public.periodos_acesso%rowtype;
  v_part public.participacoes_grupo%rowtype;
  v_grupo public.grupos_whatsapp%rowtype;
  v_nova_operacao_id uuid;
begin
  if p_aluno_id is null or p_grupo_id is null
     or p_periodo_origem_id is null or p_chave_idempotencia is null then
    raise exception 'Aluno, grupo, período original e chave são obrigatórios.';
  end if;

  -- Primeiro verifica a chave: uma repetição idêntica deve retornar a
  -- operação original mesmo que o período tenha vencido desde a solicitação.
  select op.* into v_op
  from public.operacoes_grupo_whatsapp op
  where op.chave_idempotencia = p_chave_idempotencia;

  if found then
    if v_op.acao <> 'adicionar'
       or v_op.tipo_concessao <> 'reinsercao'
       or v_op.aluno_id <> p_aluno_id
       or v_op.grupo_id <> p_grupo_id
       or v_op.periodo_origem_id <> p_periodo_origem_id
       or v_op.pagamento_id is not null
       or v_op.matricula_id is not null then
      raise exception 'Chave de idempotência já utilizada por outra solicitação.';
    end if;
    return query select v_op.id, v_op.status, v_op.periodo_origem_id;
    return;
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_aluno_id::text || ':' || p_grupo_id::text, 0)
  );

  -- Reconsulta depois do lock para cobrir chamadas concorrentes.
  select op.* into v_op
  from public.operacoes_grupo_whatsapp op
  where op.chave_idempotencia = p_chave_idempotencia
  for update;

  if found then
    if v_op.acao <> 'adicionar'
       or v_op.tipo_concessao <> 'reinsercao'
       or v_op.aluno_id <> p_aluno_id
       or v_op.grupo_id <> p_grupo_id
       or v_op.periodo_origem_id <> p_periodo_origem_id
       or v_op.pagamento_id is not null
       or v_op.matricula_id is not null then
      raise exception 'Chave de idempotência já utilizada por outra solicitação.';
    end if;
    return query select v_op.id, v_op.status, v_op.periodo_origem_id;
    return;
  end if;

  select pa.* into v_periodo
  from public.periodos_acesso pa
  where pa.id = p_periodo_origem_id
    and pa.aluno_id = p_aluno_id
    and pa.grupo_id = p_grupo_id
  for update;

  if not found then
    raise exception 'Período original não pertence ao aluno e grupo informados.';
  end if;

  if v_periodo.status not in ('ativo','agendado')
     or v_periodo.termina_em <= pg_catalog.now() then
    raise exception 'Período original sem validade vigente para uma nova reinserção.';
  end if;

  select g.* into v_grupo
  from public.grupos_whatsapp g
  where g.id = p_grupo_id
    and g.ativo = true
    and g.autorizado = true
    and g.disponivel_no_whatsapp = true
    and g.modo_operacao = 'operacao_controlada'
    and right(g.whatsapp_group_id, 5) = '@g.us';

  if not found then
    raise exception 'Grupo não autorizado ou indisponível para operação controlada.';
  end if;

  select pg.* into v_part
  from public.participacoes_grupo pg
  where pg.aluno_id = p_aluno_id
    and pg.grupo_id = p_grupo_id
  order by pg.created_at desc, pg.id desc
  limit 1
  for update;

  if not found or v_part.status not in ('removido','remocao_pendente') then
    raise exception 'Reinserção exige participação anterior removida ou em remoção pendente.';
  end if;

  if exists (
    select 1
    from public.operacoes_grupo_whatsapp op
    where op.aluno_id = p_aluno_id
      and op.grupo_id = p_grupo_id
      and op.acao = 'remover'
      and op.status in ('processando','indeterminada')
  ) then
    raise exception 'Existe remoção em processamento ou indeterminada; reconcilie antes da reinserção.';
  end if;

  insert into public.operacoes_grupo_whatsapp (
    pagamento_id, matricula_id, aluno_id, grupo_id, acao, status,
    tipo_concessao, periodo_origem_id, chave_idempotencia
  ) values (
    null, null, p_aluno_id, p_grupo_id, 'adicionar', 'pendente',
    'reinsercao', p_periodo_origem_id, p_chave_idempotencia
  )
  on conflict (chave_idempotencia) where chave_idempotencia is not null
  do nothing
  returning id into v_nova_operacao_id;

  if v_nova_operacao_id is null then
    select op.* into v_op
    from public.operacoes_grupo_whatsapp op
    where op.chave_idempotencia = p_chave_idempotencia
    for update;

    if not found
       or v_op.acao <> 'adicionar'
       or v_op.tipo_concessao <> 'reinsercao'
       or v_op.aluno_id <> p_aluno_id
       or v_op.grupo_id <> p_grupo_id
       or v_op.periodo_origem_id <> p_periodo_origem_id
       or v_op.pagamento_id is not null
       or v_op.matricula_id is not null then
      raise exception 'Conflito de idempotência para a chave informada.';
    end if;

    return query select v_op.id, v_op.status, v_op.periodo_origem_id;
    return;
  end if;

  -- Cancela somente remoções que ainda não iniciaram chamada externa.
  update public.operacoes_grupo_whatsapp op
  set status = 'cancelada',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now(),
      ultimo_erro = 'Cancelada por solicitação de reinserção.'
  where op.aluno_id = p_aluno_id
    and op.grupo_id = p_grupo_id
    and op.acao = 'remover'
    and op.status in ('pendente','falha');

  return query
  select op.id, op.status, op.periodo_origem_id
  from public.operacoes_grupo_whatsapp op
  where op.id = v_nova_operacao_id;
end;
$function$;

CREATE TRIGGER trg_ativar_matricula_apos_pagamento AFTER INSERT OR UPDATE ON pagamentos FOR EACH ROW WHEN (new.status = 'aprovado'::text) EXECUTE FUNCTION ativar_matricula_apos_pagamento();

CREATE VIEW public."vw_acessos_proximos_vencimento" WITH (security_invoker=true) AS
SELECT pa.id AS periodo_acesso_id,
    a.id AS aluno_id,
    a.nome AS aluno,
    a.telefone,
    g.id AS grupo_id,
    g.nome AS grupo,
    pa.inicio_em,
    pa.termina_em,
    pa.termina_em::date - CURRENT_DATE AS dias_para_vencer
   FROM periodos_acesso pa
     JOIN alunos a ON a.id = pa.aluno_id
     JOIN grupos_whatsapp g ON g.id = pa.grupo_id
  WHERE pa.status = 'ativo'::text AND pa.termina_em > now() AND pa.termina_em <= (now() + '7 days'::interval);

CREATE VIEW public."vw_acessos_vencidos" WITH (security_invoker=true) AS
SELECT pa.id AS periodo_acesso_id,
    a.id AS aluno_id,
    a.nome AS aluno,
    a.telefone,
    g.id AS grupo_id,
    g.nome AS grupo,
    pa.termina_em,
    pa.status AS status_periodo,
    part.status AS status_participacao
   FROM periodos_acesso pa
     JOIN alunos a ON a.id = pa.aluno_id
     JOIN grupos_whatsapp g ON g.id = pa.grupo_id
     LEFT JOIN participacoes_grupo part ON part.aluno_id = pa.aluno_id AND part.grupo_id = pa.grupo_id
  WHERE pa.status = 'vencido'::text OR pa.status = 'ativo'::text AND pa.termina_em <= now();

CREATE VIEW public."vw_matriculas_solicitadas" WITH (security_invoker=true) AS
SELECT m.id AS matricula_id,
    a.id AS aluno_id,
    a.nome AS aluno,
    c.nome AS curso,
    t.nome AS turma,
    m.data_matricula,
    m.status AS status_matricula,
    ultimo_pagamento.status AS status_ultimo_pagamento,
    ultimo_pagamento.provedor,
    ultimo_pagamento.valor AS valor_ultimo_pagamento
   FROM matriculas m
     JOIN alunos a ON a.id = m.aluno_id
     JOIN cursos c ON c.id = m.curso_id
     LEFT JOIN turmas t ON t.id = m.turma_id
     LEFT JOIN LATERAL ( SELECT pg.status,
            pg.provedor,
            pg.valor
           FROM pagamentos pg
          WHERE pg.matricula_id = m.id
          ORDER BY pg.created_at DESC
         LIMIT 1) ultimo_pagamento ON true
  WHERE m.status = 'solicitada'::text;

CREATE VIEW public."vw_notificacoes_pendentes" WITH (security_invoker=true) AS
SELECT n.id,
    n.aluno_id,
    a.nome AS aluno,
    a.telefone,
    n.grupo_id,
    g.nome AS grupo,
    n.periodo_acesso_id,
    n.tipo,
    n.canal,
    n.status,
    n.mensagem,
    n.agendada_para,
    n.tentativas,
    n.ultimo_erro,
    n.created_at
   FROM notificacoes n
     JOIN alunos a ON a.id = n.aluno_id
     LEFT JOIN grupos_whatsapp g ON g.id = n.grupo_id
  WHERE (n.status = ANY (ARRAY['pendente'::text, 'falha'::text])) AND n.agendada_para <= now();

CREATE VIEW public."vw_pagamentos_pendentes" WITH (security_invoker=true) AS
SELECT pg.id AS pagamento_id,
    a.id AS aluno_id,
    a.nome AS aluno,
    p.nome AS produto,
    pg.valor,
    pg.moeda,
    pg.provedor,
    pg.referencia_externa,
    pg.created_at AS registrado_em
   FROM pagamentos pg
     JOIN alunos a ON a.id = pg.aluno_id
     LEFT JOIN produtos p ON p.id = pg.produto_id
  WHERE pg.status = 'pendente'::text;

CREATE VIEW public."vw_remocoes_pendentes" WITH (security_invoker=true) AS
SELECT part.id AS participacao_id,
    a.id AS aluno_id,
    a.nome AS aluno,
    a.telefone,
    g.id AS grupo_id,
    g.nome AS grupo,
    part.entrou_em,
    part.status AS status_participacao
   FROM participacoes_grupo part
     JOIN alunos a ON a.id = part.aluno_id
     JOIN grupos_whatsapp g ON g.id = part.grupo_id
  WHERE part.status = 'remocao_pendente'::text;

CREATE VIEW public."vw_resumo_operacional" WITH (security_invoker=true) AS
SELECT ( SELECT count(*) AS count
           FROM vw_pagamentos_pendentes) AS pagamentos_pendentes,
    ( SELECT count(*) AS count
           FROM vw_matriculas_solicitadas) AS matriculas_solicitadas,
    ( SELECT count(*) AS count
           FROM vw_acessos_proximos_vencimento) AS acessos_vencendo_em_7_dias,
    ( SELECT count(*) AS count
           FROM vw_acessos_vencidos) AS acessos_vencidos,
    ( SELECT count(*) AS count
           FROM vw_remocoes_pendentes) AS remocoes_pendentes;

GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;


-- ACLs do schema remoto: reproduz os grants de tabelas, views e funcoes.
-- Mantem tambem os grants amplos existentes para que a homologacao reproduza o estado observado.
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC, anon, authenticated, service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.alunos TO anon;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.alunos TO authenticated;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.alunos TO service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.cursos TO anon;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.cursos TO authenticated;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.cursos TO service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.grupos_whatsapp TO anon;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.grupos_whatsapp TO authenticated;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.grupos_whatsapp TO service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.matriculas TO anon;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.matriculas TO authenticated;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.matriculas TO service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.notificacoes TO service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.pagamentos TO anon;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.pagamentos TO authenticated;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.pagamentos TO service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.participacoes_grupo TO anon;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.participacoes_grupo TO authenticated;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.participacoes_grupo TO service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.periodos_acesso TO anon;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.periodos_acesso TO authenticated;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.periodos_acesso TO service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.produtos TO anon;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.produtos TO authenticated;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.produtos TO service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.turmas TO anon;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.turmas TO authenticated;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.turmas TO service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.turmas_grupos_whatsapp TO anon;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.turmas_grupos_whatsapp TO authenticated;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.turmas_grupos_whatsapp TO service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_acessos_proximos_vencimento TO anon;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_acessos_proximos_vencimento TO authenticated;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_acessos_proximos_vencimento TO service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_acessos_vencidos TO anon;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_acessos_vencidos TO authenticated;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_acessos_vencidos TO service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_matriculas_solicitadas TO anon;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_matriculas_solicitadas TO authenticated;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_matriculas_solicitadas TO service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_notificacoes_pendentes TO service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_pagamentos_pendentes TO anon;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_pagamentos_pendentes TO authenticated;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_pagamentos_pendentes TO service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_remocoes_pendentes TO anon;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_remocoes_pendentes TO authenticated;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_remocoes_pendentes TO service_role;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_resumo_operacional TO anon;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_resumo_operacional TO authenticated;
GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.vw_resumo_operacional TO service_role;
GRANT EXECUTE ON FUNCTION public.ativar_matricula_apos_pagamento() TO service_role;
GRANT EXECUTE ON FUNCTION public.confirmar_inclusao_grupo_whatsapp(uuid, uuid, uuid, text, jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.confirmar_remocao_grupo_whatsapp(uuid, uuid, uuid, text, jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.finalizar_operacao_grupo_whatsapp(uuid, uuid, uuid, text, text, jsonb, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.finalizar_remocao_grupo_whatsapp(uuid, uuid, uuid, text, text, jsonb, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.gerar_notificacoes_automaticas() TO service_role;
GRANT EXECUTE ON FUNCTION public.iniciar_envio_notificacao(uuid, uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.marcar_notificacao_com_falha(uuid, text, integer, uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.marcar_notificacao_enviada(uuid, text, uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.marcar_notificacao_indeterminada(uuid, text, uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.processar_acessos_vencidos() TO service_role;
GRANT EXECUTE ON FUNCTION public.reconciliar_inclusao_grupo_whatsapp(uuid, boolean, jsonb, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.reconciliar_operacao_grupo_whatsapp(uuid, boolean, jsonb, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.reconciliar_remocao_grupo_whatsapp(uuid, boolean, jsonb, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.registrar_compra_curso(uuid, uuid, text, text, text, timestamp with time zone, timestamp with time zone) TO service_role;
GRANT EXECUTE ON FUNCTION public.registrar_renovacao_acesso(uuid, uuid, uuid, text, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.reivindicar_inclusao_especifica_grupo_whatsapp(uuid, uuid, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.reivindicar_notificacoes(integer, uuid, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.reivindicar_operacoes_grupo_whatsapp(uuid, integer, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.reivindicar_remocao_especifica_grupo_whatsapp(uuid, uuid, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.reivindicar_remocoes_grupo_whatsapp(uuid, integer, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.solicitar_reinsercao_grupo_whatsapp(uuid, uuid, uuid, uuid) TO service_role;
GRANT INSERT, SELECT ON TABLE public.operacoes_grupo_whatsapp TO service_role;

-- Fim do schema-base. O banco permanece sem dados de negocio.