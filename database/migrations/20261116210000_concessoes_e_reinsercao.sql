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
-- Operações antigas não têm evidência suficiente para serem
-- classificadas como reinserção ou renovação. Preserva-se a classificação
-- conservadora; novas operações recebem o tipo explícito na criação.
update public.operacoes_grupo_whatsapp
set tipo_concessao = 'primeira_concessao'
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
      (tipo_concessao = 'primeira_concessao'
        and pagamento_id is not null and matricula_id is not null
        and periodo_origem_id is null)
      or
      (tipo_concessao = 'renovacao'
        and pagamento_id is not null and matricula_id is null
        and periodo_origem_id is null)
      or
      (tipo_concessao = 'reinsercao'
        and pagamento_id is null and matricula_id is null
        and periodo_origem_id is not null)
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

  return query
  select op.id, op.status, op.periodo_origem_id
  from public.operacoes_grupo_whatsapp op
  where op.id = v_nova_operacao_id;
end;
$function$;

revoke all on function public.solicitar_reinsercao_grupo_whatsapp(uuid,uuid,uuid,uuid)
  from public, anon, authenticated;
grant execute on function public.solicitar_reinsercao_grupo_whatsapp(uuid,uuid,uuid,uuid)
  to service_role;

commit;
