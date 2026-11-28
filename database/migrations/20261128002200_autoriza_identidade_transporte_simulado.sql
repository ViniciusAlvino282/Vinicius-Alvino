begin;

create function integracao_privada.acionar_transporte_simulado(
  p_execucao_id uuid, p_titular_id uuid, p_comando text, p_alvo text, p_acao text
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  papel text;
  execucao integracao_privada.execucoes%rowtype;
  criacao public.operacoes_criacao_grupo_whatsapp%rowtype;
  mudanca public.operacoes_grupo_whatsapp%rowtype;
begin
  select i.papel into papel from integracao_privada.identidades i where i.usuario_id=p_titular_id and i.habilitada for share;
  if not found then raise exception using errcode='42501',message='Identidade de transporte indisponível.'; end if;
  select * into execucao from integracao_privada.execucoes where id=p_execucao_id for share;
  if not found then raise exception using errcode='42501',message='Execução indisponível.'; end if;
  if papel='executor' and execucao.status='ativa' then
    perform 1 from integracao_privada.autorizacoes a where a.execucao_id=p_execucao_id
      and a.usuario_id=p_titular_id and a.revogada_em is null and a.valida_ate>clock_timestamp() for share;
    if not found then raise exception using errcode='42501',message='Execução indisponível.'; end if;
  elsif papel is distinct from 'administrador' or execucao.criada_por is distinct from p_titular_id
    or execucao.status not in ('ativa','encerrando') or p_comando not in ('consultar','observar','observarCriacao') then
    raise exception using errcode='42501',message='Execução indisponível.';
  end if;

  if p_comando='consultar' then
    return integracao_privada.consultar_grupo_simulado(p_execucao_id,p_alvo);
  elsif p_comando in ('criar','observarCriacao') then
    select * into criacao from public.operacoes_criacao_grupo_whatsapp
      where id=p_alvo::uuid and execucao_integracao_id=p_execucao_id;
    if found then
      perform pg_advisory_xact_lock(hashtextextended(criacao.turma_id::text,0));
      select * into criacao from public.operacoes_criacao_grupo_whatsapp
        where id=p_alvo::uuid and execucao_integracao_id=p_execucao_id for update;
    end if;
    if not found or (papel='executor' and criacao.executor_integracao_lease_id is distinct from p_titular_id) then
      raise exception using errcode='42501',message='Criação indisponível para o titular.';
    end if;
    if p_comando='criar' then
      return integracao_privada.executar_criacao_simulada(p_execucao_id,criacao.id);
    end if;
    return integracao_privada.observar_criacao_simulada(p_execucao_id,criacao.id);
  elsif p_comando in ('alterar','observar') then
    select * into mudanca from public.operacoes_grupo_whatsapp
      where id=p_alvo::uuid and execucao_integracao_id=p_execucao_id;
    if found then
      perform pg_advisory_xact_lock(hashtextextended(mudanca.aluno_id::text||':'||mudanca.grupo_id::text,0));
      select * into mudanca from public.operacoes_grupo_whatsapp
        where id=p_alvo::uuid and execucao_integracao_id=p_execucao_id for update;
    end if;
    if not found or (papel='executor' and mudanca.executor_integracao_lease_id is distinct from p_titular_id) then
      raise exception using errcode='42501',message='Mutação indisponível para o titular.';
    end if;
    if p_comando='alterar' then
      return integracao_privada.executar_mudanca_simulada(p_execucao_id,mudanca.id,p_acao);
    end if;
    return integracao_privada.observar_mudanca_simulada(p_execucao_id,mudanca.id);
  end if;
  raise exception using errcode='42501',message='Comando indisponível.';
end;
$$;

revoke all on function integracao_privada.acionar_transporte_simulado(uuid,uuid,text,text,text)
  from public, anon, authenticated, service_role, magika_integracao, magika_integracao_api;
grant execute on function integracao_privada.acionar_transporte_simulado(uuid,uuid,text,text,text) to magika_simulador;

commit;
