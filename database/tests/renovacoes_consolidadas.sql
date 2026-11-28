-- Usa as fixtures de renovacoes_sobreposicao_fixture.sql. Rollback preserva o banco.
begin;
do $$
declare
  grupo constant uuid := 'a9000000-0000-4000-8000-000000000003';
  turma constant uuid := 'a9000000-0000-4000-8000-000000000002';
  outro constant uuid := 'a9000000-0000-4000-8000-000000000004';
  pr constant uuid := 'a9000000-0000-4000-8000-000000000031';
  fuso constant text := 'America/Sao_Paulo';
  hoje date := (clock_timestamp() at time zone fuso)::date;
  w uuid := gen_random_uuid();
  evid constant jsonb := '{"consulta_whatsapp_confirmada":true,"membro_encontrado":true,"membro_ja_estava_no_grupo":true}';
  aluno uuid;
  p uuid;
  op public.operacoes_grupo_whatsapp%rowtype;
  claim record;
  resultado record;
  replay record;
  i integer;
  compra timestamptz;
  inicio timestamptz;
  fim timestamptz;
  base uuid;
  sucessor uuid;
  sucessor_anterior uuid;
  limite timestamptz;
  outra_turma uuid := gen_random_uuid();
  outro_produto uuid := gen_random_uuid();
begin
  update public.turmas set inicio_em = ((hoje - 30) + time '20:00') at time zone fuso,
    fuso_horario = fuso where id = turma;

  for i in 1..14 loop
    aluno := gen_random_uuid();
    insert into public.alunos(id,nome,telefone) values(aluno,'Consolidacao fixture '||i,'+5581910000'||lpad(i::text,2,'0'));
    compra := (hoje + time '14:35') at time zone fuso;
    if i in (2,14) then compra := (hoje + time '22:35') at time zone fuso; end if;
    if i = 3 then compra := ((hoje-1) + time '23:55') at time zone fuso; end if;
    if i = 5 then compra := ((hoje-10) + time '14:35') at time zone fuso; end if;
    if i in (8,9) then compra := ((hoje-2) + time '14:35') at time zone fuso; end if;
    inicio := ((compra at time zone fuso)::date + time '20:00') at time zone fuso;
    fim := ((inicio at time zone fuso) + interval '3 days') at time zone fuso;
    base := null;
    sucessor := null;

    if i = 1 then
      insert into public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status,created_at)
      values(aluno,grupo,inicio-interval '30 days',inicio-interval '10 days','vencido',inicio-interval '31 days');
    elsif i = 4 then
      insert into public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status)
      values(aluno,grupo,inicio+interval '1 day',inicio+interval '2 days','agendado');
    elsif i in (8,9) then
      insert into public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status,created_at)
      values(aluno,grupo,inicio-interval '30 days',inicio,'vencido',inicio-interval '31 days')
      returning id into base;
      insert into public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status,renovado_de)
      values(aluno,grupo,inicio,inicio+interval '3 days','ativo',base) returning id into sucessor;
      if i = 9 then
        sucessor_anterior := sucessor;
        insert into public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status,renovado_de)
        values(aluno,grupo,inicio+interval '3 days',inicio+interval '6 days','agendado',sucessor_anterior)
        returning id into sucessor;
      end if;
      select termina_em into strict inicio from public.periodos_acesso where id=sucessor;
      fim := ((inicio at time zone fuso) + interval '3 days') at time zone fuso;
    elsif i = 10 then
      update public.turmas set inicio_em=null where id=turma;
    elsif i = 11 then
      update public.turmas set inicio_em=((hoje-30)+time '20:00') at time zone fuso where id=turma;
      insert into public.turmas(id,curso_id,nome,data_inicio,data_fim,status,inicio_em,fuso_horario)
      select outra_turma,curso_id,'Fixture vinculo ambiguo',data_inicio,data_fim,status,inicio_em,fuso_horario from public.turmas where id=turma;
      insert into public.turmas_grupos_whatsapp(turma_id,grupo_whatsapp_id,ativo) values(outra_turma,grupo,true);
      insert into public.produtos(id,nome,tipo,preco,duracao_dias) values(outro_produto,'Renovacao ambigua','periodo_acesso',10,3);
    elsif i = 14 then
      insert into public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status,created_at)
      values(aluno,grupo,inicio-interval '1 day',inicio+interval '1 hour','vencido',inicio-interval '2 days');
    elsif i = 12 then
      delete from public.turmas_grupos_whatsapp where turma_id=outra_turma and grupo_whatsapp_id=grupo;
    end if;

    insert into public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status)
    values(aluno,outro,inicio-interval '40 days',fim+interval '60 days','ativo');

    insert into public.pagamentos(aluno_id,produto_id,grupo_id,valor,status,provedor,referencia_externa,comprado_em,pago_em)
    values(aluno,case when i=11 then outro_produto else pr end,grupo,10,
      case when i=12 then 'pendente' else 'aprovado' end,'manual','AUD-CONSOLIDACAO-'||i,compra,clock_timestamp())
    returning id into p;
    if exists(select 1 from public.periodos_acesso where pagamento_id=p) then
      raise exception 'Pagamento criou concessao sem presenca (cenario %)',i;
    end if;
    if i=12 then
      if exists(select 1 from public.operacoes_grupo_whatsapp where pagamento_id=p) then
        raise exception 'Pagamento nao aprovado gerou operacao';
      end if;
      continue;
    end if;
    select * into strict op from public.operacoes_grupo_whatsapp where pagamento_id=p;
    if op.periodo_base_id is distinct from base
      or (op.renovacao_referencia->>'comprado_em')::timestamptz is distinct from compra then
      raise exception 'Referencia original incorreta no cenario %',i;
    end if;
    if i in (4,5,10,11,14) then
      if exists(select 1 from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,op.id,240))
        or exists(select 1 from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,op.id,240)) then
        raise exception 'Cenario administrativo foi reivindicado: %',i;
      end if;
      select * into strict op from public.operacoes_grupo_whatsapp where id=op.id;
      if op.agendada_para is distinct from 'infinity'::timestamptz
         or op.ultimo_erro is distinct from (case i when 4 then 'lacuna_com_periodo_futuro'
             when 5 then 'validade_contratual_vencida' when 14 then 'referencia_colide_com_historico'
             else 'configuracao_oficial_ausente_ou_ambigua' end)
         or op.status is distinct from (case when i=5 then 'cancelada' else 'pendente' end)
         or (select status from public.pagamentos where id=p) <> 'aprovado' then
        raise exception 'Encaminhamento administrativo incorreto: %',i;
      end if;
      raise notice 'Cenario % encaminhado: %',i,op.ultimo_erro;
      continue;
    end if;

    select * into strict claim from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,op.id,240);
    if i in (6,7) then
      -- Induz a passagem da janela contratual nos pontos entre RPCs.
      update public.operacoes_grupo_whatsapp set renovacao_referencia =
        renovacao_referencia || jsonb_build_object('inicio',clock_timestamp()-interval '10 days') where id=op.id;
      if i=6 then
        if public.validar_renovacao_antes_mutacao_whatsapp(op.id,w,claim.lease_token)->>'autorizada' is distinct from 'false' then
          raise exception 'Preflight autorizou mutacao apos validade integralmente vencida';
        end if;
        if not exists(select 1 from public.operacoes_grupo_whatsapp where id=op.id and status='cancelada'
             and ultimo_erro='validade_contratual_vencida') then
          raise exception 'Preflight permitiu mutacao apos validade integralmente vencida';
        end if;
      else
        begin
          perform public.confirmar_inclusao_grupo_whatsapp(op.id,w,claim.lease_token,null,evid);
          raise exception 'Confirmacao tardia inesperada';
        exception when raise_exception then
          if sqlerrm <> 'Renovacao bloqueada: validade_contratual_vencida.' then raise; end if;
        end;
        if not exists(select 1 from public.operacoes_grupo_whatsapp where id=op.id and status='processando') then
          raise exception 'Confirmacao sem efeito mudou op com mutacao externa possivel';
        end if;
      end if;
      if exists(select 1 from public.periodos_acesso where pagamento_id=p) then
        raise exception 'Validade expirada criou periodo';
      end if;
      continue;
    end if;

    select * into strict resultado from public.confirmar_inclusao_grupo_whatsapp(op.id,w,claim.lease_token,null,evid);
    if resultado.inicio_em is distinct from inicio or resultado.termina_em is distinct from fim
      or not exists(select 1 from public.periodos_acesso where id=resultado.periodo_acesso_id
        and pagamento_id=p and grupo_id=grupo and renovado_de is not distinct from sucessor) then
      raise exception 'Contrato ou predecessor incorreto no cenario %',i;
    end if;
    raise notice 'Cenario % datas: % - %',i,inicio,fim;
    if i=13 then
      update public.periodos_acesso set inicio_em=clock_timestamp()-interval '7 days',
        termina_em=clock_timestamp()-interval '4 days',status='vencido' where id=resultado.periodo_acesso_id;
      update public.participacoes_grupo set status='removido',saiu_em=clock_timestamp() where aluno_id=aluno and grupo_id=grupo;
      select * into strict replay from public.confirmar_inclusao_grupo_whatsapp(op.id,w,claim.lease_token,null,evid);
      if to_jsonb(replay) is distinct from to_jsonb(resultado)
         or (select pagamento_id from public.registrar_renovacao_acesso(aluno,grupo,pr,'manual','AUD-CONSOLIDACAO-13','aprovado')) is distinct from p then
        raise exception 'Replay apos expiracao perdeu resultado ou pagamento';
      end if;
      update public.operacoes_grupo_whatsapp set status='pendente' where id=op.id;
      if exists(select 1 from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,op.id,240))
         or exists(select 1 from public.participacoes_grupo where aluno_id=aluno and grupo_id=grupo and status='membro')
         or (select count(*) from public.periodos_acesso where pagamento_id=p)<>1 then
        raise exception 'Nova solicitacao com pagamento vencido provocou reinsercao ou duplicidade';
      end if;
    end if;
  end loop;
end $$;
rollback;
