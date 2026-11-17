-- Migration de revisão: concessões explícitas e reinserção sem pagamento.
-- Aplicação deliberadamente separada: NÃO executar automaticamente nesta etapa.
-- Banco alvo: Supabase/PostgreSQL. Requer revisão dos workers antes da implantação.

begin;

-- 1. A operação precisa declarar sua intenção; não inferir reinserção somente
-- pelo status atual da participação, pois ele pode mudar entre tentativas.
alter table public.operacoes_grupo_whatsapp
  add column if not exists tipo_concessao text,
  add column if not exists periodo_origem_id uuid,
  add column if not exists chave_idempotencia uuid;

-- Backfill conservador: operações antigas com pagamento ficam como primeira
-- concessão. Não há evidência suficiente para reclassificar renovações antigas.
update public.operacoes_grupo_whatsapp
set tipo_concessao = case
  when acao = 'adicionar' and pagamento_id is null then 'reinsercao'
  else 'primeira_concessao'
end
where tipo_concessao is null;

alter table public.operacoes_grupo_whatsapp
  alter column tipo_concessao set default 'primeira_concessao',
  alter column tipo_concessao set not null;

alter table public.operacoes_grupo_whatsapp
  drop constraint if exists operacoes_grupo_whatsapp_referencias_por_acao_check;

alter table public.operacoes_grupo_whatsapp
  add constraint operacoes_grupo_whatsapp_referencias_por_acao_check
  check (
    (acao = 'adicionar' and (
      (tipo_concessao in ('primeira_concessao','renovacao')
        and pagamento_id is not null and matricula_id is not null)
      or
      (tipo_concessao = 'reinsercao'
        and pagamento_id is null and periodo_origem_id is not null)
    ))
    or
    (acao = 'remover' and tipo_concessao = 'primeira_concessao'
      and pagamento_id is null and matricula_id is null
      and periodo_origem_id is null)
  );

alter table public.operacoes_grupo_whatsapp
  add constraint operacoes_grupo_whatsapp_tipo_concessao_check
  check (tipo_concessao in ('primeira_concessao','renovacao','reinsercao'));

alter table public.operacoes_grupo_whatsapp
  add constraint operacoes_grupo_whatsapp_periodo_origem_fkey
  foreign key (periodo_origem_id)
  references public.periodos_acesso(id)
  on delete restrict;

create unique index if not exists operacoes_grupo_whatsapp_chave_idempotencia_uidx
  on public.operacoes_grupo_whatsapp(chave_idempotencia)
  where chave_idempotencia is not null;

create index if not exists operacoes_grupo_whatsapp_concessao_pendente_idx
  on public.operacoes_grupo_whatsapp(aluno_id, grupo_id, tipo_concessao, status)
  where acao = 'adicionar';

-- 2. A RPC de reinserção cria somente a operação. Não cria pagamento,
-- matrícula ou período. A chave do chamador torna a solicitação idempotente.
create or replace function public.solicitar_reinsercao_grupo_whatsapp(
  p_aluno_id uuid,
  p_grupo_id uuid,
  p_periodo_origem_id uuid,
  p_chave_idempotencia uuid
)
returns table(operacao_id uuid, status text, periodo_origem_id uuid)
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_periodo public.periodos_acesso%rowtype;
  v_grupo public.grupos_whatsapp%rowtype;
  v_part public.participacoes_grupo%rowtype;
  v_operacao_id uuid;
begin
  if p_chave_idempotencia is null then
    raise exception 'A chave de idempotência é obrigatória.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_aluno_id::text || ':' || p_grupo_id::text, 0)
  );

  select * into v_periodo
  from public.periodos_acesso pa
  where pa.id = p_periodo_origem_id
    and pa.aluno_id = p_aluno_id
    and pa.grupo_id = p_grupo_id
  for update;

  if not found then
    raise exception 'Período original não encontrado para o aluno e grupo informados.';
  end if;

  if v_periodo.status not in ('ativo','agendado','vencido')
     or v_periodo.termina_em <= pg_catalog.now() then
    raise exception 'O período original não possui validade vigente para reinserção.';
  end if;

  select * into v_grupo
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

  select * into v_part
  from public.participacoes_grupo pg
  where pg.aluno_id = p_aluno_id
    and pg.grupo_id = p_grupo_id
  order by pg.created_at desc, pg.id desc
  limit 1
  for update;

  if not found or v_part.status not in ('removido','remocao_pendente') then
    raise exception 'Reinserção exige participação anterior removida ou em remoção pendente.';
  end if;

  -- Uma remoção que já esteja em execução não pode coexistir com reinserção.
  if exists (
    select 1 from public.operacoes_grupo_whatsapp op
    where op.aluno_id = p_aluno_id
      and op.grupo_id = p_grupo_id
      and op.acao = 'remover'
      and op.status = 'processando'
  ) then
    raise exception 'Existe remoção em processamento; reconcilie antes de solicitar reinserção.';
  end if;

  update public.operacoes_grupo_whatsapp
  set status = 'cancelada',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now(),
      ultimo_erro = 'Cancelada por solicitação de reinserção.'
  where aluno_id = p_aluno_id
    and grupo_id = p_grupo_id
    and acao = 'remover'
    and status in ('pendente','falha');

  insert into public.operacoes_grupo_whatsapp (
    pagamento_id, matricula_id, aluno_id, grupo_id, acao, status,
    tipo_concessao, periodo_origem_id, chave_idempotencia
  )
  values (
    null, null, p_aluno_id, p_grupo_id, 'adicionar', 'pendente',
    'reinsercao', p_periodo_origem_id, p_chave_idempotencia
  )
  on conflict (chave_idempotencia) where chave_idempotencia is not null
  do nothing
  returning id into v_operacao_id;

  if v_operacao_id is null then
    select op.id into v_operacao_id
    from public.operacoes_grupo_whatsapp op
    where op.chave_idempotencia = p_chave_idempotencia;
  end if;

  return query
  select op.id, op.status, op.periodo_origem_id
  from public.operacoes_grupo_whatsapp op
  where op.id = v_operacao_id;
end;
$function$;

revoke all on function public.solicitar_reinsercao_grupo_whatsapp(uuid,uuid,uuid,uuid)
  from public, anon, authenticated;
grant execute on function public.solicitar_reinsercao_grupo_whatsapp(uuid,uuid,uuid,uuid)
  to service_role;

commit;
