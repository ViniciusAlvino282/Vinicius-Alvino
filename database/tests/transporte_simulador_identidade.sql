begin;
do $$
declare
  contexto jsonb := (select dados from auditoria_transporte.contexto);
  escopo uuid := (contexto->>'execucao')::uuid;
  outro_escopo uuid := (contexto->>'outroEscopo')::uuid;
  grupo_a record;
  grupo_b record;
  lid constant text := '998877665544@lid';
begin
  select e.id,e.jid,p.pn into strict grupo_a from integracao_privada.efeitos_criacao_simulada e
    join integracao_privada.participantes_simulados p on p.evento_id=e.id
    where e.operacao_id=(contexto->'criacao'->0->>'operacao_id')::uuid and not p.administrador
      and p.pn=contexto->>'participanteIncluido';
  select e.id,e.jid,p.pn into grupo_b from integracao_privada.efeitos_criacao_simulada e
    join integracao_privada.participantes_simulados p on p.evento_id=e.id
    where e.operacao_id=(contexto->'criacao'->1->>'operacao_id')::uuid and not p.administrador
    order by p.pn limit 1;
  update integracao_privada.participantes_simulados p set lid='998877665544@lid'
    where p.evento_id=grupo_a.id and p.pn=grupo_a.pn;
  execute 'set local role magika_simulador';
  if integracao_privada.verificar_identidade_simulada(escopo,grupo_a.jid,grupo_a.pn,grupo_a.pn)<>'verificado'
    or integracao_privada.verificar_identidade_simulada(escopo,grupo_a.jid,lid,grupo_a.pn)<>'verificado'
    or integracao_privada.verificar_identidade_simulada(escopo,grupo_a.jid,'112233@lid',grupo_a.pn)<>'sem_vinculo'
    or integracao_privada.verificar_identidade_simulada(escopo,grupo_a.jid,lid,grupo_b.pn)<>'divergente'
    or integracao_privada.verificar_identidade_simulada(outro_escopo,grupo_a.jid,lid,grupo_a.pn)<>'sem_vinculo' then
    raise exception 'Identificação PN/LID incompatível.';
  end if;
  reset role;
  update integracao_privada.participantes_simulados p set lid='998877665544@lid'
    where p.evento_id=grupo_b.id and p.pn=grupo_b.pn;
  execute 'set local role magika_simulador';
  if integracao_privada.verificar_identidade_simulada(escopo,grupo_a.jid,lid,grupo_a.pn)<>'ambiguo' then
    raise exception 'Vínculo ambíguo foi aceito.';
  end if;
end
$$;
rollback;
