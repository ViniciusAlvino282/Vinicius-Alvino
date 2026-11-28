-- PROPOSTA INATIVA: sem aplicação permanente; preservar histórico.
-- Motor de modelos configuráveis; config só vale na criação de notificações futuras.
-- A resolução do bot é conservadora: somente quando há exatamente UM bot ativo
-- e habilitado. Com zero ou múltiplos bots, mantém o comportamento legado.
create or replace function magika_private.modelo_notificacao_bot_unico(p_tipo text)
returns table(mensagem text, antecedencia_dias integer)
language sql stable set search_path = ''
as $$
  select cn.mensagem,cn.antecedencia_dias
  from public.configuracoes_notificacoes cn
  join public.bots b on b.id=cn.bot_id
  where cn.tipo_notificacao = p_tipo and cn.ativo
    and b.ativo and b.habilitado_operacao
    and (select count(*) from public.bots b2
         where b2.ativo and b2.habilitado_operacao)=1
  limit 1;
$$;

create or replace function magika_private.antecedencia_notificacao_futura(
 p_tipo text,p_padrao integer
) returns integer
language sql stable set search_path=''
as $$
  select pg_catalog.coalesce(
    (select m.antecedencia_dias from magika_private.modelo_notificacao_bot_unico(p_tipo) m),
    p_padrao
  );
$$;

create or replace function magika_private.renderizar_notificacao_futura(
  p_tipo text,p_fallback text,p_aluno text,p_grupo text,
  p_curso text,p_turma text,p_termina_em timestamptz
) returns text
language plpgsql stable set search_path=''
as $$
declare
 v_template text;
 v_resultado text;
begin
 select m.mensagem into v_template
 from magika_private.modelo_notificacao_bot_unico(p_tipo) m;
 if v_template is null then return p_fallback; end if;
 -- Se um modelo estiver inválido, preferir erro explícito em vez de disparar
 -- uma mensagem com chaves de substituição.
 v_resultado:=magika_private.crm_validar_modelo_mensagem(v_template);
 v_resultado:=pg_catalog.replace(v_resultado,'{nome_aluno}',pg_catalog.coalesce(p_aluno,''));
 v_resultado:=pg_catalog.replace(v_resultado,'{nome_curso}',pg_catalog.coalesce(p_curso,''));
 v_resultado:=pg_catalog.replace(v_resultado,'{nome_grupo}',pg_catalog.coalesce(p_grupo,''));
 v_resultado:=pg_catalog.replace(v_resultado,'{nome_turma}',pg_catalog.coalesce(p_turma,''));
 v_resultado:=pg_catalog.replace(v_resultado,'{data_vencimento}',
   case when p_termina_em is null then '' else
   pg_catalog.to_char(p_termina_em at time zone 'America/Sao_Paulo','DD/MM/YYYY') end);
 return v_resultado;
end;
$$;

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
    magika_private.renderizar_notificacao_futura('acesso_proximo_vencimento',
      'Olá, ' || a.nome || '! Seu acesso ao grupo ' || g.nome ||
      ' está próximo do vencimento, em ' ||
      pg_catalog.to_char(pa.termina_em at time zone 'America/Recife', 'DD/MM/YYYY') ||
      '. Se desejar continuar, entre em contato para renovar.',
      a.nome, g.nome, (
        select c.nome from public.matriculas m join public.cursos c on c.id=m.curso_id
        where m.id=pa.matricula_id limit 1
      ), (select t.nome from public.turmas t where t.id=g.turma_id),
      pa.termina_em),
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
    and pa.termina_em <= pg_catalog.now() + (
      magika_private.antecedencia_notificacao_futura('acesso_proximo_vencimento',7)
      * interval '1 day'
    )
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
    magika_private.renderizar_notificacao_futura('acesso_vencido',
      'Olá, ' || a.nome || '! Seu período de acesso ao grupo ' || g.nome ||
      ' terminou em ' ||
      pg_catalog.to_char(pa.termina_em at time zone 'America/Recife', 'DD/MM/YYYY') ||
      '. Caso queira continuar, entre em contato para renovar.',
      a.nome, g.nome, (
        select c.nome from public.matriculas m join public.cursos c on c.id=m.curso_id
        where m.id=pa.matricula_id limit 1
      ), (select t.nome from public.turmas t where t.id=g.turma_id),
      pa.termina_em),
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
    magika_private.renderizar_notificacao_futura('remocao_pendente',
      'A participação de ' || a.nome || ' no grupo ' || g.nome ||
      ' está pendente de remoção por término do acesso.',
      a.nome, g.nome, (select c.nome from public.turmas t
        join public.cursos c on c.id=t.curso_id where t.id=g.turma_id),
      (select t.nome from public.turmas t where t.id=g.turma_id),
      null),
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
$function$


-- A função NÃO modifica mensagens existentes em public.notificacoes.
-- O worker deve enviar exclusivamente public.notificacoes.mensagem.
-- Validação obrigatória: gerar com modelos configurados, fallback sem config,
-- dois bots ativos, idempotência (chave_evento), e não-regressão.
