begin;

create function integracao_privada.verificar_identidade_simulada(
  p_execucao_id uuid, p_jid_grupo text, p_identificador text, p_pn_esperado text
) returns text language plpgsql stable security definer set search_path = '' as $$
declare
  grupo uuid;
  candidatos text[];
begin
  if p_pn_esperado is null or p_pn_esperado !~ '^[1-9][0-9]{7,14}@s[.]whatsapp[.]net$'
    or p_identificador is null then return 'inconclusivo'; end if;
  select e.id into grupo from integracao_privada.efeitos_criacao_simulada e
    join integracao_privada.grupos_simulados g on g.evento_id=e.id
    where e.execucao_id=p_execucao_id and e.jid=p_jid_grupo;
  if not found then return 'sem_vinculo'; end if;

  if p_identificador ~ '^[0-9]+@lid$' then
    select array_agg(distinct p.pn) into candidatos from integracao_privada.participantes_simulados p
      join integracao_privada.efeitos_criacao_simulada e on e.id=p.evento_id
      where e.execucao_id=p_execucao_id and p.lid=p_identificador;
    if cardinality(candidatos)>1 then return 'ambiguo'; end if;
    if not exists(select 1 from integracao_privada.participantes_simulados p
      where p.evento_id=grupo and p.lid=p_identificador) then return 'sem_vinculo'; end if;
    if candidatos[1] is distinct from p_pn_esperado then return 'divergente'; end if;
    if (select count(distinct p.lid) from integracao_privada.participantes_simulados p
      join integracao_privada.efeitos_criacao_simulada e on e.id=p.evento_id
      where e.execucao_id=p_execucao_id and p.pn=p_pn_esperado)>1 then return 'ambiguo'; end if;
    return 'verificado';
  end if;

  if p_identificador !~ '^[1-9][0-9]{7,14}@s[.]whatsapp[.]net$' then return 'inconclusivo'; end if;
  if p_identificador is distinct from p_pn_esperado then return 'divergente'; end if;
  if exists(select 1 from integracao_privada.participantes_simulados p
    where p.evento_id=grupo and p.pn=p_identificador) then return 'verificado'; end if;
  return 'sem_vinculo';
end;
$$;

revoke all on function integracao_privada.verificar_identidade_simulada(uuid,text,text,text)
  from public, anon, authenticated, service_role, magika_integracao, magika_integracao_api;
grant execute on function integracao_privada.verificar_identidade_simulada(uuid,text,text,text) to magika_simulador;

commit;
