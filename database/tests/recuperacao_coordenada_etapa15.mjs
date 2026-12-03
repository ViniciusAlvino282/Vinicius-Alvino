import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'

// O journal sintetico fica em memoria fora dos dois bancos e nunca vai aos logs.
export function prepararRecuperacaoCoordenada(sql) {
 const alvo=randomUUID(), elegivel=randomUUID()
 const origem=JSON.parse(sql(`SELECT jsonb_build_object('worker',v.worker_id,'usuario',v.usuario_id,
   'bot',b.id,'aluno',a.id) FROM magika_private.vinculos_workers_operacionais v
   JOIN public.sessoes_bot s ON s.id=v.sessao_id JOIN public.bots b ON b.id=s.bot_id
   CROSS JOIN public.alunos a WHERE b.nome='Fixture concorrente journal' AND a.nome=b.nome;`))
 for(const id of Object.values(origem)) assert.match(id,/^[0-9a-f-]{36}$/)
 const {worker,usuario,bot,aluno}=origem
 const esquema=sql("SELECT quote_ident(n.nspname) FROM pg_extension e JOIN pg_namespace n ON n.oid=e.extnamespace WHERE e.extname='pgcrypto';")
 assert.match(esquema,/^[a-z_][a-z0-9_]*$/)
 const reivindicar=`public.reivindicar_notificacoes(100,'${worker}',180)`
 const papelWorker=`PERFORM set_config('request.jwt.claims',jsonb_build_object('sub','${usuario}','role','authenticated')::text,true);
  SET LOCAL ROLE authenticated;`
 sql(`DO $lab$ DECLARE lease uuid; BEGIN
  UPDATE public.bots SET habilitado_operacao=true WHERE id='${bot}';
  UPDATE magika_private.vinculos_workers_operacionais SET revogado_em=NULL WHERE worker_id='${worker}';
  INSERT INTO public.notificacoes(id,aluno_id,tipo,canal,chave_evento,mensagem,agendada_para)
   VALUES('${alvo}','${aluno}','mensagem_manual','whatsapp','${alvo}','Fixture C3',now()-interval '1 day');
  ${papelWorker}
  SELECT lease_token INTO STRICT lease FROM ${reivindicar} WHERE notificacao_id='${alvo}';
  ASSERT (public.reservar_envio_notificacao('${alvo}','${worker}',lease)->>'notificacaoId')='${alvo}';
  RESET ROLE;
  UPDATE public.notificacoes SET lease_expires_at=now()-interval '1 second' WHERE id='${alvo}';
  INSERT INTO public.notificacoes(id,aluno_id,tipo,canal,chave_evento,mensagem)
   VALUES('${elegivel}','${aluno}','mensagem_manual','whatsapp','${elegivel}','Fixture C3');
 END $lab$;`)
 const envelope=(fase,instante)=>JSON.parse(sql(`WITH registro AS (
  SELECT jsonb_build_object('versao',1,'ambiente','PRODUCAO','execucaoId',NULL,
   'tentativaId',t.id,'notificacaoId',t.notificacao_id,'workerId',t.worker_id,'sessaoId',t.sessao_id,
   'messageId',t.referencia_transporte,'fase','${fase}','observadoEm','${instante}')::text AS conteudo,
   t.id,c.chave FROM magika_private.tentativas_notificacao t
   JOIN magika_private.chaves_recuperacao_journal_notificacao c ON c.worker_id=t.worker_id
    AND c.vigente_desde<=t.marcador AND coalesce(c.vigente_ate,'infinity')>t.marcador
   WHERE t.notificacao_id='${alvo}')
  SELECT jsonb_build_object('tentativa',id,'conteudo',conteudo,'assinatura',encode(
   ${esquema}.hmac(convert_to(E'magika:notificacao:v1\\n'||conteudo,'UTF8'),chave,'sha256'),'hex')) FROM registro;`))
 const preparado=envelope('preparada',new Date().toISOString())
 const reserva=JSON.parse(preparado.conteudo)
 const efeitos=[]
 return {
  simularEfeito() {
   assert.equal(efeitos.length,0)
   efeitos.push(reserva.messageId)
   return envelope('retorno_local',new Date().toISOString())
  },
  reconciliar(restaurado,retorno) {
   const ingerir=({tentativa,conteudo,assinatura})=>{
    // Apenas valores sinteticos gerados acima. Hex elimina interpolacao de texto SQL.
    assert.ok(/^[0-9a-f-]{36}$/.test(tentativa) && /^[0-9a-f]{64}$/.test(assinatura))
    const hex=Buffer.from(conteudo).toString('hex')
    return `public.crm_recuperar_evidencia_journal_notificacao('${tentativa}',convert_from(decode('${hex}','hex'),'UTF8'),'${assinatura}')`
   }
   restaurado(`DO $lab$ DECLARE a uuid; s uuid; preparada jsonb; r jsonb; i uuid:=gen_random_uuid(); ids uuid[]; BEGIN
    ASSERT (SELECT status='processando' AND envio_iniciado_em IS NOT NULL FROM public.notificacoes WHERE id='${alvo}');
    ASSERT NOT EXISTS (SELECT FROM magika_private.evidencias_notificacao WHERE tentativa_id='${reserva.tentativaId}');
    SELECT p.usuario_id,ss.id INTO STRICT a,s FROM magika_private.usuarios_perfis p
     JOIN auth.sessions ss ON ss.user_id=p.usuario_id WHERE p.ativo AND p.perfil='administrador'
      AND (ss.not_after IS NULL OR ss.not_after>clock_timestamp()) ORDER BY ss.id LIMIT 1;
    PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',s)::text,true);
    SET LOCAL ROLE authenticated;
    ASSERT (${ingerir(retorno)}->>'resultado')='fora_de_ordem';
    preparada:=${ingerir(preparado)};
    r:=${ingerir(retorno)};
    ASSERT preparada->>'resultado'='registrada' AND r->>'resultado'='registrada';
    ASSERT ${ingerir(retorno)}=jsonb_build_object('resultado','ja_registrada','evidencia_id',r->'evidencia_id');
    RESET ROLE;
    ${papelWorker}
    SELECT array_agg(notificacao_id) INTO ids FROM ${reivindicar};
    ASSERT '${elegivel}'::uuid=ANY(ids) AND NOT ('${alvo}'::uuid=ANY(ids));
    RESET ROLE;
    ASSERT (SELECT status='resultado_indeterminado' AND tentativas=1 AND lease_token IS NULL AND enviada_em IS NULL
     FROM public.notificacoes WHERE id='${alvo}');
    ASSERT (SELECT count(*)=1 FROM magika_private.tentativas_notificacao WHERE notificacao_id='${alvo}'
     AND id='${reserva.tentativaId}' AND referencia_transporte='${reserva.messageId}' AND worker_id='${worker}');
    ASSERT (SELECT count(*)=2 FROM magika_private.evidencias_notificacao WHERE tentativa_id='${reserva.tentativaId}'
     AND referencia_transporte='${reserva.messageId}');
    PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',s)::text,true);
    SET LOCAL ROLE authenticated;
    ASSERT public.crm_solicitar_investigacao_notificacao(i,'${alvo}','${reserva.tentativaId}','Fixture C3')=i;
    ASSERT public.crm_decidir_investigacao_notificacao(i,'inconclusivo','Fixture C3',ARRAY[(r->>'evidencia_id')::uuid])=i;
    RESET ROLE;
    ASSERT (SELECT status FROM public.notificacoes WHERE id='${alvo}')='resultado_indeterminado';
   END $lab$;`)
   assert.deepEqual(efeitos,[reserva.messageId])
   console.log('OK C3: efeito simulado apos backup, journal reconciliado, identidade preservada e retomada sem reenvio')
  }
 }
}
