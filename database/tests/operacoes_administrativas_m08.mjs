import assert from 'node:assert/strict'
import { createHmac, randomUUID } from 'node:crypto'

export async function ensaiarOperacoesAdministrativas({ gateway, contas, post, client, segredoSintetico }) {
 assert.match(gateway,/^http:\/\/127\.0\.0\.1:\d+$/)
 const rpc=gateway+'/rest/v1/rpc/'
 const login=async perfil=>{
  const r=await post(gateway+'/auth/v1/token?grant_type=password',contas[perfil])
  assert.equal(r.status,200)
  return r.dados
 }
 const admin=await login('administrador'), oper=await login('operador')
 const chamada=async(t,acao,dados,pedido=randomUUID())=>{
  try {
   return await post(rpc+'crm_executar_operacao_administrativa',{p_acao:acao,p_pedido:pedido,p_payload:JSON.stringify(dados)},t?.access_token)
  }catch(erro){
   const {rows}=await client.query(`SELECT datname,wait_event_type,wait_event,pg_blocking_pids(pid) AS bloqueadores
    FROM pg_stat_activity WHERE state='active' AND pid<>pg_backend_pid()`)
   throw Error(acao+' '+JSON.stringify(rows),{cause:erro})
  }
 }
 const listar=async(t,modulo,busca='')=>{
  const r=await post(rpc+'crm_listar_operacoes_administrativas',{p_modulo:modulo,p_busca:busca},t?.access_token)
  assert.equal(r.status,200,JSON.stringify(r.dados))
  return r.dados
 }
 const ok=async(...args)=>{
  const r=await chamada(...args)
  assert.equal(r.status,200,JSON.stringify(r.dados))
  return r.dados
 }
 const neg=async(t,acao,dados={},codigo='42501')=>{
  const r=await chamada(t,acao,dados)
  assert.equal(r.dados.code,codigo,acao+' '+JSON.stringify(r.dados))
 }
 const query=async(sql,args=[]) => (await client.query(sql,args)).rows
 const prefix='ADM M08 '+randomUUID().slice(0,8)
 const alunoDados={nome:'  '+prefix+'  Aluno ',email:prefix.replaceAll(' ','').toUpperCase()+'@example.com',telefone:'+55 (81) 99990-0887'}
 const pedido=randomUUID(), curso=randomUUID(), produto=randomUUID()
 const acoes=['cadastrar_aluno','editar_aluno','cadastrar_turma','editar_turma','registrar_pagamento','aprovar_pagamento','ativar_matricula','solicitar_remocao']
 const resto=[
  ...['alunos','turmas','matriculas','pagamentos'].flatMap(nome=>[
   ['POST',nome,{}],['PATCH',nome+'?id=eq.'+alvoInexistente(),{}]
  ]),
  ['POST','rpc/registrar_compra_curso',{p_aluno_id:alvoInexistente(),p_produto_id:alvoInexistente(),p_provedor:'manual',p_referencia_externa:prefix,p_status_pagamento:'pendente'}],
  ['POST','rpc/registrar_renovacao_acesso',{p_aluno_id:alvoInexistente(),p_grupo_id:alvoInexistente(),p_produto_id:alvoInexistente(),p_provedor:'manual',p_referencia_externa:prefix}],
  ['POST','rpc/processar_acessos_vencidos',{}],
  ['POST','rpc/reivindicar_remocao_especifica_grupo_whatsapp',{p_worker_id:alvoInexistente(),p_operacao_id:alvoInexistente()}]
 ]
 function alvoInexistente(){return '00000000-0000-4000-8000-000000000001'}
 const fronteira=async t=>{
  for(const [method,path,dados] of resto){
   const r=await fetch(gateway+'/rest/v1/'+path,{method,body:JSON.stringify(dados),redirect:'error',signal:AbortSignal.timeout(5000),
    headers:{'Content-Type':'application/json',...(t?{Authorization:'Bearer '+t.access_token}:{})}})
   assert.equal(r.status,t?403:401,method+' '+path)
   assert.equal((await r.json()).code,'42501')
  }
 }
 await fronteira(null)
 await fronteira(admin)
 await fronteira(oper)
 for(const acao of acoes)await neg(null,acao)
 assert.match(segredoSintetico,/^[a-f0-9]{64}$/)
 const [cabecalho,corpo]=oper.access_token.split('.')
 const claims=JSON.parse(Buffer.from(corpo,'base64url'))
 claims.exp=Math.floor(Date.now()/1000)-120
 const payload=cabecalho+'.'+Buffer.from(JSON.stringify(claims)).toString('base64url')
 const expirado={access_token:payload+'.'+createHmac('sha256',segredoSintetico).update(payload).digest('base64url')}
 for(const acao of acoes)assert.equal((await chamada(expirado,acao,{})).status,401)
 await query('UPDATE magika_private.usuarios_perfis SET ativo=false WHERE usuario_id=$1',[oper.user.id])
 for(const acao of acoes)await neg(oper,acao)
 await query('UPDATE magika_private.usuarios_perfis SET ativo=true WHERE usuario_id=$1',[oper.user.id])
 for(const acao of ['aprovar_pagamento','ativar_matricula'])await neg(oper,acao)
 await neg(admin,'cadastrar_aluno',{nome:''},'22023')
 const concorrentes=await Promise.all([ok(oper,'cadastrar_aluno',alunoDados,pedido),ok(oper,'cadastrar_aluno',alunoDados,pedido)])
 assert.deepEqual(concorrentes[0],concorrentes[1])
 const aluno=concorrentes[0].id
 assert.equal(concorrentes[0].telefone,'+5581999900887')
 assert.equal(concorrentes[0].email,alunoDados.email.toLowerCase())
 await neg(admin,'cadastrar_aluno',alunoDados,'23505')
 const [antes]=await listar(oper,'alunos',prefix)
 await neg(admin,'editar_aluno',{id:randomUUID(),nome:'Ausente',versao:'0'},'PT404')
 const editado={...antes,nome:prefix+' Editado'}
 await ok(admin,'editar_aluno',editado)
 await neg(oper,'editar_aluno',editado,'PT412')
 assert.equal((await listar(admin,'alunos',prefix))[0].nome,editado.nome)
 console.log('[OK] Magika CRM | Laboratório descartável | Administração | Cadastro e edição de aluno confirmados pela API.')
 await query("INSERT INTO public.cursos(id,nome,formato) VALUES($1,$2,'turma')",[curso,prefix])
 const inicio=(await query(`SELECT to_char((now() AT TIME ZONE 'America/Sao_Paulo')-interval '1 day','YYYY-MM-DD"T"HH24:MI:SS') AS inicio`))[0].inicio
 const turmaDados={nome:prefix+' Turma',curso_id:curso,inicio_local:inicio}
 await neg(oper,'cadastrar_turma',{...turmaDados,curso_id:randomUUID()},'PT404')
 await neg(admin,'cadastrar_turma',{...turmaDados,inicio_local:null},'22023')
 const turma=(await ok(admin,'cadastrar_turma',turmaDados)).id
 assert.equal((await query('SELECT count(*)::int AS n FROM public.turmas_grupos_whatsapp WHERE turma_id=$1',[turma]))[0].n,0)
 await neg(admin,'cadastrar_turma',turmaDados,'23505')
 let [antesTurma]=await listar(oper,'turmas',prefix)
 await ok(oper,'editar_turma',{...antesTurma,nome:prefix+' Turma editada'})
 await neg(oper,'editar_turma',antesTurma,'PT412')
 ;[antesTurma]=await listar(oper,'turmas',prefix)
 console.log('[OK] Magika CRM | Laboratório descartável | Administração | Cadastro e edição de turma confirmados pela API.')
 await query(`INSERT INTO public.produtos(id,curso_id,turma_id,nome,tipo,preco,duracao_dias)
  VALUES($1,$2,$3,$4,'matricula_turma',100,30)`,[produto,curso,turma,prefix])
 const dadosPg={aluno_id:aluno,produto_id:produto,valor:'100.00',referencia:prefix}
 await neg(oper,'registrar_pagamento',{...dadosPg,valor:1},'22023')
 await neg(oper,'registrar_pagamento',{...dadosPg,matricula_id:randomUUID()},'22023')
 const pagamento=await ok(oper,'registrar_pagamento',dadosPg)
 assert.equal(pagamento.status,'pendente')
 assert.equal((await listar(oper,'matriculas',prefix)).find(m=>m.id===pagamento.matricula_id).status,'solicitada')
 await neg(admin,'registrar_pagamento',dadosPg,'23505')
 await neg(admin,'ativar_matricula',{pagamento_id:pagamento.id,matricula_id:pagamento.matricula_id,justificativa:'Teste sintético sem aprovação'},'22023')
 await neg(admin,'editar_turma',{...antesTurma,inicio_local:'2031-12-01T18:00'},'PT409')
 await neg(oper,'aprovar_pagamento',{pagamento_id:pagamento.id})
 const aprovar=()=>ok(admin,'aprovar_pagamento',{pagamento_id:pagamento.id})
 const aprovacoes=await Promise.all([aprovar(),aprovar()])
 assert.equal(aprovacoes[0].pago_em,aprovacoes[1].pago_em)
 assert.equal((await listar(oper,'matriculas',prefix)).find(m=>m.id===pagamento.matricula_id).status,'ativa')
 assert.equal((await listar(admin,'pagamentos',prefix))[0].status,'aprovado')
 assert.equal((await query('SELECT count(*)::int AS n FROM public.periodos_acesso WHERE matricula_id=$1',[pagamento.matricula_id]))[0].n,0)
 const jid='120363000000008587@g.us'
 // Simula uma matrícula legada solicitada que já recebeu aprovação. O fluxo
 // principal acima sempre passa pelo gatilho e não precisa da ação manual.
 const legado=(await query("INSERT INTO public.alunos(nome,telefone) VALUES($1,'+5581999900888') RETURNING id",[prefix+' Legado']))[0].id
 const matricula=(await query(`INSERT INTO public.matriculas(aluno_id,curso_id,turma_id,produto_id)
   VALUES($1,$2,$3,$4) RETURNING id`,[legado,curso,turma,produto]))[0].id
 const pgLegado=await ok(admin,'registrar_pagamento',{...dadosPg,aluno_id:legado,matricula_id:matricula,referencia:prefix+' legado'})
 await client.query('BEGIN')
 try {
  await client.query('ALTER TABLE public.pagamentos DISABLE TRIGGER trg_ativar_matricula_apos_pagamento')
  await client.query("UPDATE public.pagamentos SET status='aprovado',pago_em=now() WHERE id=$1",[pgLegado.id])
  await client.query('ALTER TABLE public.pagamentos ENABLE TRIGGER trg_ativar_matricula_apos_pagamento')
  await client.query('COMMIT')
 }catch(erro){await client.query('ROLLBACK');throw erro}
 const pedidoAtivacao={pagamento_id:pgLegado.id,matricula_id:matricula,justificativa:'Regularização de matrícula sintética aprovada'}
 await neg(oper,'ativar_matricula',pedidoAtivacao)
 const tokenAtivacao=randomUUID()
 assert.equal((await ok(admin,'ativar_matricula',pedidoAtivacao,tokenAtivacao)).status,'ativa')
 await ok(admin,'ativar_matricula',pedidoAtivacao,tokenAtivacao)
 await neg(admin,'ativar_matricula',pedidoAtivacao,'PT409')
 const [auditoria]=await query(`SELECT count(*)::int AS total,count(DISTINCT perfil)::int AS perfis
  FROM magika_private.auditoria_operacoes_administrativas WHERE pedido=$1 OR alvo=ANY($2::uuid[])`,
  [pedido,[aluno,turma,pagamento.id,matricula]])
 assert.deepEqual(auditoria,{total:7,perfis:2})
 for(const perfil of ['administrador','operador']){
  const revogada=await login(perfil)
  const logout=await fetch(gateway+'/auth/v1/logout?scope=local',{method:'POST',
   headers:{Authorization:'Bearer '+revogada.access_token},signal:AbortSignal.timeout(5000)})
  assert.equal(logout.status,204)
  for(const acao of acoes)await neg(revogada,acao)
  await fronteira(revogada)
 }
 console.log('[OK] Administração. 60 respostas de acesso negado verificadas, incluindo token expirado e perfil desativado.')
 console.log('[OK] Administração. Validados perfis, ausência e revogação de sessão, cadastros, edições, concorrência, pagamentos, ativação e registros de auditoria.')
 let grupo,periodo,periodoRenovado,pagamentoRenovacao
 return {
  criacao:{turma,jid},
  async prepararInclusao(){
   const [op]=await query(`SELECT id,grupo_id FROM public.operacoes_grupo_whatsapp WHERE pagamento_id=$1
    AND acao='adicionar' AND tipo_concessao='primeira_concessao'`,[pagamento.id])
   assert.ok(op,'Criação do grupo deve gerar a operação da matrícula aprovada pelo CRM')
   grupo=op.grupo_id
   return {idOperacao:op.id,jid,telefone:'5581999900887'}
  },
  async prepararRenovacao(){
   ;[periodo]=await query("SELECT id,inicio_em,termina_em FROM public.periodos_acesso WHERE pagamento_id=$1 AND status='ativo'",[pagamento.id])
   assert.ok(periodo)
   assert.equal(periodo.inicio_em.toISOString(),(await query('SELECT inicio_em FROM public.turmas WHERE id=$1',[turma]))[0].inicio_em.toISOString())
   const [produtoRenovacao]=await query(`INSERT INTO public.produtos(curso_id,turma_id,nome,tipo,preco,duracao_dias)
    VALUES($1,$2,$3,'periodo_acesso',50,5) RETURNING id`,[curso,turma,prefix+' Renovação'])
   const args=[aluno,grupo,produtoRenovacao.id,prefix+' renovação']
   const sql="SELECT pagamento_id FROM public.registrar_renovacao_acesso($1,$2,$3,'manual',$4,'aprovado')"
   const [registrada]=await query(sql,args)
   const [repetida]=await query(sql,args)
   assert.deepEqual(registrada,repetida)
   pagamentoRenovacao=registrada.pagamento_id
   const [op]=await query("SELECT id FROM public.operacoes_grupo_whatsapp WHERE pagamento_id=$1 AND tipo_concessao='renovacao'",[pagamentoRenovacao])
   assert.ok(op)
   return {idOperacao:op.id,jid,telefone:'5581999900887',jaPresente:true}
  },
  async verificarRenovacao(){
   ;[periodoRenovado]=await query('SELECT id,inicio_em,termina_em FROM public.periodos_acesso WHERE pagamento_id=$1',[pagamentoRenovacao])
   assert.ok(periodoRenovado)
   assert.equal(periodoRenovado.inicio_em.toISOString(),periodo.termina_em.toISOString())
   assert.deepEqual((await query('SELECT id,inicio_em,termina_em FROM public.periodos_acesso WHERE id=$1',[periodo.id]))[0],periodo)
   console.log('[OK] Concessões de acesso. A primeira vigência começa no início oficial da turma. A renovação começa no término da vigência anterior. Histórico preservado.')
  },
  async prepararRemocao(){
   const dadosRem={aluno_id:aluno,turma_id:turma,grupo_id:grupo,justificativa:'Solicitação sintética após o vencimento'}
   await neg(oper,'solicitar_remocao',dadosRem,'PT409')
   // A passagem de tempo é induzida somente na fixture.
   await query(`UPDATE public.periodos_acesso SET inicio_em= inicio_em-interval '40 days',
     termina_em=termina_em-interval '40 days',status='vencido' WHERE id=ANY($1::uuid[])`,[[periodo.id,periodoRenovado.id]])
   const historico=await query('SELECT id,termina_em FROM public.periodos_acesso WHERE id=ANY($1::uuid[]) ORDER BY id',[[periodo.id,periodoRenovado.id]])
   const [idempotente,duplicada]=await Promise.all([
    chamada(oper,'solicitar_remocao',dadosRem),chamada(admin,'solicitar_remocao',dadosRem)
   ])
   assert.deepEqual([idempotente.status,duplicada.status].sort(),[200,409],JSON.stringify([idempotente,duplicada]))
   const operacao=idempotente.status===200?idempotente.dados:duplicada.dados
   assert.ok((await listar(oper,'remocoes',prefix)).some(r=>r.id===operacao.id))
   return {idOperacao:operacao.id,jid,telefone:'5581999900887',historico}
  },
  async verificarRemocao(fixture){
   assert.deepEqual(await query('SELECT id,termina_em FROM public.periodos_acesso WHERE id=ANY($1::uuid[]) ORDER BY id',
    [[periodo.id,periodoRenovado.id]]),fixture.historico)
   assert.equal((await listar(oper,'remocoes',prefix)).find(r=>r.id===fixture.idOperacao).status,'concluida')
   assert.equal((await query("SELECT count(*)::int AS total FROM magika_private.auditoria_operacoes_administrativas WHERE acao='solicitar_remocao' AND alvo=$1",
    [fixture.idOperacao]))[0].total,1)
   console.log('[OK] Remoção simulada após vencimento da concessão de acesso. 1 solicitação registrada sob concorrência. Registro de auditoria preservado.')
  },
  async prepararFixturesVisuais(){
   const perfis=['1366 administrador','1366 operador','390 administrador','390 operador']
   await client.query('BEGIN')
   try{
    // Legado sintético para que o navegador possa exercitar a confirmação ADM06.
    await client.query('ALTER TABLE public.pagamentos DISABLE TRIGGER trg_ativar_matricula_apos_pagamento')
    for(const [i,perfil] of perfis.entries()){
     const [a]=await query('INSERT INTO public.alunos(nome,telefone) VALUES($1,$2) RETURNING id',
      ['Fixture ativação '+perfil,'+55819999018'+String(i).padStart(2,'0')])
     const [m]=await query('INSERT INTO public.matriculas(aluno_id,curso_id,turma_id,produto_id) VALUES($1,$2,$3,$4) RETURNING id',
      [a.id,curso,turma,produto])
     await query(`INSERT INTO public.pagamentos(aluno_id,matricula_id,produto_id,valor,status,pago_em,duracao_dias_contratada)
      VALUES($1,$2,$3,100,'aprovado',now(),30)`,[a.id,m.id,produto])
     const [r]=await query('INSERT INTO public.alunos(nome,telefone) VALUES($1,$2) RETURNING id',
      ['Fixture remoção '+perfil,'+55819999019'+String(i).padStart(2,'0')])
     const [v]=await query(`INSERT INTO public.matriculas(aluno_id,curso_id,turma_id,produto_id,status)
      VALUES($1,$2,$3,$4,'ativa') RETURNING id`,[r.id,curso,turma,produto])
     await query("INSERT INTO public.participacoes_grupo(aluno_id,grupo_id,status) VALUES($1,$2,'membro')",[r.id,grupo])
     await query(`INSERT INTO public.periodos_acesso(aluno_id,matricula_id,grupo_id,inicio_em,termina_em,status)
      VALUES($1,$2,$3,now()-interval '45 days',now()-interval '15 days','vencido')`,[r.id,v.id,grupo])
    }
    await client.query('ALTER TABLE public.pagamentos ENABLE TRIGGER trg_ativar_matricula_apos_pagamento')
    await client.query('COMMIT')
   }catch(erro){await client.query('ROLLBACK');throw erro}
  }
 }
}
