-- Testes de lease com fixture persistente, sem mutacao duravel (ROLLBACK).
begin;
do $tests$
declare
 v_op uuid := 'adeddf72-c247-40e8-9ee6-10a54fe0d23e';
 v_worker uuid := pg_catalog.gen_random_uuid();
 v_token uuid := pg_catalog.gen_random_uuid();
 v_outro uuid := pg_catalog.gen_random_uuid();
 v_status text;
 v_marker timestamptz;
 v_claim record;
begin
 -- Nenhum worker antigo pode iniciar chamada com token incorreto.
 update public.operacoes_grupo_whatsapp
 set status='processando', worker_id=v_worker, lease_token=v_token,
     lease_expires_at=pg_catalog.now()+interval '120 seconds',
     chamada_externa_iniciada_em=null, agendada_para=pg_catalog.now()
 where id=v_op and status='concluida';
 if not found then raise exception 'Fixture de renovacao nao concluida.'; end if;
 if public.iniciar_chamada_externa_grupo_whatsapp(v_op,v_outro,v_token) then
   raise exception 'FALHA: worker errado iniciou chamada.';
 end if;
 if public.iniciar_chamada_externa_grupo_whatsapp(v_op,v_worker,v_outro) then
   raise exception 'FALHA: token errado iniciou chamada.';
 end if;
 if not public.iniciar_chamada_externa_grupo_whatsapp(v_op,v_worker,v_token) then
   raise exception 'FALHA: lease valido nao autorizou inicio.';
 end if;
 if public.iniciar_chamada_externa_grupo_whatsapp(v_op,v_worker,v_token) then
   raise exception 'FALHA: inicio externo duplicado.';
 end if;
 update public.operacoes_grupo_whatsapp
 set lease_expires_at=pg_catalog.now()-interval '1 second' where id=v_op;
 select * into v_claim from public.reivindicar_inclusao_especifica_grupo_whatsapp(v_outro,v_op,240);
 select status,chamada_externa_iniciada_em into v_status,v_marker
 from public.operacoes_grupo_whatsapp where id=v_op;
 if v_status is distinct from 'indeterminada' or v_marker is null or v_claim.operacao_id is not null then
   raise exception 'FALHA: lease expirado apos chamada deve ser indeterminado.';
 end if;
 -- Simula crash ANTES de iniciar chamada: marcador nulo, lease expirado.
 update public.operacoes_grupo_whatsapp
 set status='processando', worker_id=v_worker, lease_token=v_token,
     lease_expires_at=pg_catalog.now()-interval '1 second',
     chamada_externa_iniciada_em=null where id=v_op;
 if public.iniciar_chamada_externa_grupo_whatsapp(v_op,v_worker,v_token) then
   raise exception 'FALHA: lease expirado autorizou chamada externa.';
 end if;
 select * into v_claim from public.reivindicar_inclusao_especifica_grupo_whatsapp(v_outro,v_op,240);
 select status into v_status from public.operacoes_grupo_whatsapp where id=v_op;
 if v_status not in ('pendente','processando') then
   raise exception 'FALHA: lease expirado antes da chamada nao recuperou: %',v_status;
 end if;
 if v_status='processando' and v_claim.operacao_id is distinct from v_op then
   raise exception 'FALHA: lease retomado sem claim valido.';
 end if;
 raise notice 'APROVADO: token, worker, inicio unico, expiracao antes/depois e bloqueio de retry incerto.';
end;
$tests$;
rollback;