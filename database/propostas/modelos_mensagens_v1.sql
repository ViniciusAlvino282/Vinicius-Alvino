-- MAGIKA CRM: proposta SQL versionada para modelos de mensagens.
-- NÃO APLICAR automaticamente ao projeto Supabase atual.
-- Objetivo: validação, pré-visualização, edição admin/operador e histórico.
-- Dependências existentes: public.configuracoes_notificacoes, public.auditoria_configuracoes,
-- magika_private.perfil(), auth.uid(), RPCs públicas crm_*.
-- A geração de notificações e os workers NÃO são alterados nesta etapa.

create or replace function magika_private.crm_validar_modelo_mensagem(p_mensagem text)
returns text
language plpgsql
set search_path = ''
as $$
declare
  v_mensagem text := pg_catalog.btrim(p_mensagem);
  v_variavel text[];
  v_residual text;
begin
  if v_mensagem is null or pg_catalog.char_length(v_mensagem) < 1
     or pg_catalog.char_length(v_mensagem) > 4000 then
    raise exception 'A mensagem deve conter entre 1 e 4000 caracteres'
      using errcode = '22023';
  end if;

  for v_variavel in
    select regexp_matches(v_mensagem, '[{]([^{}]+)[}]', 'g')
  loop
    if v_variavel[1] not in ('nome_aluno', 'nome_curso', 'data_vencimento',
                              'nome_grupo', 'nome_turma') then
      raise exception 'Variável não permitida: %', v_variavel[1]
        using errcode = '22023';
    end if;
  end loop;

  v_residual := regexp_replace(v_mensagem, '[{](nome_aluno|nome_curso|data_vencimento|nome_grupo|nome_turma)[}]', '', 'g');
  if pg_catalog.strpos(v_residual, '{') > 0 or pg_catalog.strpos(v_residual, '}') > 0 then
    raise exception 'Marcador de variável inválido ou incompleto'
      using errcode = '22023';
  end if;
  return v_mensagem;
end;
$$;

-- Edição de mensagem e antecedência sem permissão para alternar o campo ativo.
-- O trigger de auditoria existente registra INSERT/UPDATE com usuário e conteúdo.
create or replace function magika_private.crm_salvar_configuracao_notificacao(
  p_bot_id uuid, p_tipo text, p_mensagem text, p_antecedencia integer
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_retorno jsonb;
  v_mensagem text;
begin
  if auth.uid() is null
     or coalesce(magika_private.perfil(), '') not in ('administrador','operador') then
    raise exception 'Acesso negado' using errcode = '42501';
  end if;
  if p_bot_id is null or pg_catalog.btrim(p_tipo) = ''
     or p_tipo is null or pg_catalog.char_length(p_tipo) > 100 then
    raise exception 'Bot e tipo de notificação são obrigatórios' using errcode = '22023';
  end if;
  if p_antecedencia is null or p_antecedencia < 0 or p_antecedencia > 365 then
    raise exception 'Antecedência fora do intervalo 0..365 dias' using errcode = '22023';
  end if;
  v_mensagem := magika_private.crm_validar_modelo_mensagem(p_mensagem);
  insert into public.configuracoes_notificacoes (
    bot_id,tipo_notificacao,mensagem,antecedencia_dias
  ) values (p_bot_id,pg_catalog.btrim(p_tipo),v_mensagem,p_antecedencia)
  on conflict (bot_id,tipo_notificacao) do update
    set mensagem = excluded.mensagem, antecedencia_dias = excluded.antecedencia_dias
  where (public.configuracoes_notificacoes.mensagem,
         public.configuracoes_notificacoes.antecedencia_dias)
        is distinct from (excluded.mensagem,excluded.antecedencia_dias);

  select pg_catalog.to_jsonb(c) into v_retorno
  from public.configuracoes_notificacoes c
  where c.bot_id = p_bot_id and c.tipo_notificacao = pg_catalog.btrim(p_tipo);
  return v_retorno;
end;
$$;

create or replace function magika_private.crm_previsualizar_modelo_mensagem(
  p_mensagem text, p_variaveis jsonb default '{}'::jsonb
) returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_resultado text;
  v_chave text;
begin
  if auth.uid() is null
     or coalesce(magika_private.perfil(), '') not in ('administrador','operador') then
    raise exception 'Acesso negado' using errcode = '42501';
  end if;
  if pg_catalog.jsonb_typeof(p_variaveis) <> 'object' then
    raise exception 'Variáveis devem ser um objeto JSON' using errcode = '22023';
  end if;
  v_resultado := magika_private.crm_validar_modelo_mensagem(p_mensagem);
  for v_chave in select pg_catalog.unnest(array[
    'nome_aluno','nome_curso','data_vencimento','nome_grupo','nome_turma'
  ])
  loop
    v_resultado := pg_catalog.replace(v_resultado, '{' || v_chave || '}',
      pg_catalog.left(coalesce(p_variaveis ->> v_chave,
        case v_chave
          when 'nome_aluno' then 'Aluno de exemplo'
          when 'nome_curso' then 'Curso de exemplo'
          when 'data_vencimento' then '30/11/2026'
          when 'nome_grupo' then 'Grupo de exemplo'
          else 'Turma de exemplo'
        end), 200));
  end loop;
  return v_resultado;
end;
$$;

create or replace function public.crm_previsualizar_modelo_mensagem(
  p_mensagem text, p_variaveis jsonb default '{}'::jsonb
) returns text
language sql
set search_path = ''
as $$
  select magika_private.crm_previsualizar_modelo_mensagem(p_mensagem, p_variaveis);
$$;

create or replace function magika_private.crm_historico_modelo_mensagem(
  p_configuracao_id uuid, p_limite integer default 30
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_resultado jsonb;
begin
  if auth.uid() is null
     or coalesce(magika_private.perfil(), '') not in ('administrador','operador') then
    raise exception 'Acesso negado' using errcode = '42501';
  end if;
  if p_configuracao_id is null or p_limite is null or p_limite < 1 or p_limite > 100 then
    raise exception 'Parâmetros inválidos' using errcode = '22023';
  end if;
  select coalesce(pg_catalog.jsonb_agg(
    pg_catalog.jsonb_build_object(
      'data', x.created_at,
      'usuario_id', x.usuario_id,
      'operacao', x.operacao,
      'mensagem_anterior', x.anterior ->> 'mensagem',
      'mensagem_nova', x.novo ->> 'mensagem',
      'antecedencia_anterior', x.anterior -> 'antecedencia_dias',
      'antecedencia_nova', x.novo -> 'antecedencia_dias'
    ) order by x.created_at desc
  ), '[]'::jsonb) into v_resultado
  from (
    select a.* from public.auditoria_configuracoes a
    where a.tabela = 'configuracoes_notificacoes'
      and (a.novo ->> 'id' = p_configuracao_id::text
        or a.anterior ->> 'id' = p_configuracao_id::text)
    order by a.created_at desc limit p_limite
  ) x;
  return v_resultado;
end;
$$;

create or replace function public.crm_historico_modelo_mensagem(
  p_configuracao_id uuid, p_limite integer default 30
) returns jsonb
language sql
set search_path = ''
as $$
  select magika_private.crm_historico_modelo_mensagem(p_configuracao_id, p_limite);
$$;

-- Não expor RPCs a usuários anônimos.
revoke all on function public.crm_previsualizar_modelo_mensagem(text,jsonb) from public, anon;
revoke all on function public.crm_historico_modelo_mensagem(uuid,integer) from public, anon;
grant execute on function public.crm_previsualizar_modelo_mensagem(text,jsonb) to authenticated;
grant execute on function public.crm_historico_modelo_mensagem(uuid,integer) to authenticated;


-- Ativação separada: somente administrador. Editar texto/prazo não ativa o modelo.
create or replace function magika_private.crm_alterar_modelo_ativo(
 p_configuracao_id uuid,p_ativo boolean
) returns jsonb
language plpgsql
security definer
set search_path=''
as $active_body$
declare v_result jsonb;
begin
 if auth.uid() is null or coalesce(magika_private.perfil(),'') <> 'administrador' then
   raise exception 'Acesso negado' using errcode='42501';
 end if;
 if p_configuracao_id is null or p_ativo is null then
   raise exception 'Parâmetros inválidos' using errcode='22023';
 end if;
 update public.configuracoes_notificacoes
 set ativo=p_ativo
 where id=p_configuracao_id and ativo is distinct from p_ativo;
 select pg_catalog.to_jsonb(c) into v_result from public.configuracoes_notificacoes c
 where c.id=p_configuracao_id;
 if v_result is null then raise exception 'Modelo não encontrado' using errcode='P0002'; end if;
 return v_result;
end;
$active_body$;

create or replace function public.crm_alterar_modelo_ativo(
 p_configuracao_id uuid,p_ativo boolean
) returns jsonb
language sql
set search_path=''
as $active_sql$ select magika_private.crm_alterar_modelo_ativo(p_configuracao_id,p_ativo); $active_sql$;

revoke all on function public.crm_alterar_modelo_ativo(uuid,boolean) from public,anon;
grant execute on function public.crm_alterar_modelo_ativo(uuid,boolean) to authenticated;

-- A RPC preexistente passa a editar templates e prazos para admin/operador,
-- mas não concede permissão de habilitar modelos ou automações globais.
revoke all on function public.crm_salvar_configuracao_notificacao(uuid,text,text,integer)
  from public,anon;
grant execute on function public.crm_salvar_configuracao_notificacao(uuid,text,text,integer)
  to authenticated;

-- Execução pendente: testes positivos e negativos com auth.uid() real,
-- operador/admin, anon, placeholders inválidos, versionamento e duplicatas.
-- Não modificar public.gerar_notificacoes_automaticas() nem linhas em
-- public.notificacoes existentes nesta proposta.
