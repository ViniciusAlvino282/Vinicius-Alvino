import assert from 'node:assert/strict'
import { readFileSync, writeFileSync } from 'node:fs'
const inventory=JSON.parse(readFileSync(new URL('../admin/etapa15/appsmith-queries-consolidado.json',import.meta.url),'utf8'))
const admin='00000000-0000-4000-8000-000000000001'
const target='00000000-0000-4000-8000-000000000002'
const operator='00000000-0000-4000-8000-000000000003'
const inactive='00000000-0000-4000-8000-000000000004'
const unknown='00000000-0000-4000-8000-000000000099'
const adminOnly=new Set(['crm_alterar_modelo_ativo','crm_atualizar_bot','crm_atualizar_configuracoes_bot','crm_atualizar_configuracoes_sistema','crm_atualizar_parametros_gerais','crm_atualizar_usuario_acesso','crm_cadastrar_bot','crm_consultar_auditoria_acessos','crm_consultar_auditoria_configuracoes','crm_curso_publicacao_mvp','crm_decidir_reinicio_bot','crm_listar_usuarios_acesso'])
const actors=[['admin','authenticated',admin],['operator','authenticated',operator],['inactive','authenticated',inactive],['unknown','authenticated',unknown],['no_identity','authenticated',null],['anon','anon',admin],['service_no_identity','service_role',null]]
const q=v=>"'"+String(v).replaceAll("'","''")+"'"
export async function homologarRpcAppsmith(client, output) {
 const sql=(s,p)=>client.query(s,p)
 const {rows:[identity]}=await sql('select current_database() banco,current_user papel,session_user sessao')
 assert.match(identity.banco,/^magika_concorrencia_[a-f0-9]{10}$/)
 assert.equal(identity.papel,'postgres');assert.equal(identity.sessao,'postgres')
 assert.equal(inventory.rpc.length,33)
 const names=[...new Set(inventory.rpc.map(x=>x.nome))]
 assert.equal(names.length,32)
 const actual=(await sql("select proname nome,pg_get_function_identity_arguments(p.oid) assinatura from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and proname=any($1::text[])",[names])).rows
 const key=r=>r.nome+'('+r.assinatura+')'
 assert.deepEqual(actual.map(key).sort(),inventory.rpc.map(key).sort())
 const evidence={scope:'synthetic SQL roles and claims; not Auth or HTTP',cases:[],isolation:[]}
 await sql('BEGIN')
 try {
  const {rows:[b]}=await sql("insert into public.bots(nome,telefone) values ('Bot fixture RPC','+558170009901') returning id")
  await sql("insert into public.configuracoes_bot(bot_id) values ($1) on conflict do nothing",[b.id])
  await sql("insert into public.configuracoes_sistema(id) values (1) on conflict do nothing")
  const {rows:[c]}=await sql("insert into public.configuracoes_notificacoes(bot_id,tipo_notificacao,mensagem) values ($1,'mensagem_manual','Fixture RPC') returning id",[b.id])
  const {rows:[course]}=await sql("insert into public.cursos(nome,formato) values ('Curso fixture RPC','turma') returning id")
  const {rows:[req]}=await sql("insert into magika_private.solicitacoes_reinicio_bot(bot_id,solicitante_id,justificativa) values ($1,$2,'Fixture reinicio admin') returning id",[b.id,admin])
  const {rows:[b2]}=await sql("insert into public.bots(nome) values ('Bot fixture reinicio operador') returning id")
  const {rows:[b3]}=await sql("insert into public.bots(nome) values ('Bot fixture nova solicitacao') returning id")
  const {rows:[reqOp]}=await sql("insert into magika_private.solicitacoes_reinicio_bot(bot_id,solicitante_id,justificativa) values ($1,$2,'Fixture reinicio operador') returning id",[b2.id,operator])
  await sql("insert into auth.sessions(id,user_id,created_at,updated_at,aal) values (gen_random_uuid(),$1,now(),now(),'aal2'),(gen_random_uuid(),$2,now(),now(),'aal1')",[admin,operator])
  const bot=q(b.id)+'::uuid',cfg=q(c.id)+'::uuid',curso=q(course.id)+'::uuid',request=q(req.id)+'::uuid'
  const payload=q(JSON.stringify({nome:'Curso fixture novo RPC',formato:'turma'}))
  const args={
   crm_alterar_modelo_ativo:cfg+',true',
   crm_atualizar_bot:bot+",'Bot alterado','+558170009902'",
   crm_atualizar_configuracoes_bot:bot+',4,45',
   crm_atualizar_configuracoes_sistema:"'Magika fixture','claro'",
   crm_atualizar_parametros_gerais:"'pt-BR','America/Sao_Paulo'",
   crm_atualizar_usuario_acesso:q(target)+"::uuid,'operador',false,'Fixture autorizacao RPC'",
   crm_cadastrar_bot:"'Bot novo fixture RPC','+558170009903'",
   crm_consultar_auditoria_acessos:'',
   crm_consultar_auditoria_configuracoes:'',
   crm_consultar_configuracoes_bot:bot,
   crm_consultar_configuracoes_sistema:'',
   crm_consultar_meu_perfil:'',
   crm_consultar_minhas_sessoes:'',
   crm_consultar_preferencias_pessoais:'',
   crm_consultar_sessoes_bot:bot,
   crm_curso_conteudo_mvp:curso,
   crm_curso_item_salvar_mvp:"'modulo',"+q(JSON.stringify({curso_id:course.id,titulo:'Modulo fixture RPC'}))+'::jsonb',
   crm_curso_publicacao_mvp:curso+",'pausado'",
   crm_cursos_listar_mvp:'',
   crm_dashboard_relatorios:'',
   crm_dashboard_snapshot:'',
   crm_decidir_reinicio_bot:request+",false,'Fixture decisao'",
   crm_historico_modelo_mensagem:cfg+',10',
   crm_listar_bots:'',
   crm_listar_notificacoes_configuradas:bot,
   crm_listar_solicitacoes_reinicio_bot:'100',
   crm_listar_usuarios_acesso:'',
   crm_previsualizar_modelo_mensagem:"'Ola {nome_aluno}','{\"nome_aluno\":\"Fixture\"}'::jsonb",
   crm_salvar_configuracao_notificacao:bot+",'mensagem_manual','Fixture atualizada',8",
   crm_salvar_preferencias_pessoais:"'escuro','grande'",
   crm_solicitar_reinicio_bot:q(b3.id)+'::uuid'+",'Fixture solicitacao RPC'"
  }
  assert.equal(Object.keys(args).length,31)
  for(const rpc of inventory.rpc) {
   const params=rpc.nome==='crm_curso_salvar_form_mvp'?payload+(rpc.assinatura==='jsonb'?'::jsonb':'::text'):args[rpc.nome]
   assert.notEqual(params,undefined,key(rpc))
   for(const [actor,role,id] of actors) {
    const allowed=actor==='admin'||(actor==='operator'&&!adminOnly.has(rpc.nome))
    await sql('SAVEPOINT rpc_case')
    let result,error
    try {
     await sql("select set_config('request.jwt.claims',$1,true)",[JSON.stringify({sub:id,role})])
     await sql('SET LOCAL ROLE '+role)
     result=(await sql('SELECT public.'+rpc.nome+'('+params+') AS value')).rows[0].value
     if(allowed && rpc.nome==='crm_curso_publicacao_mvp') {
      await sql('RESET ROLE')
      const {rows:[updated]}=await sql('select status_publicacao from public.cursos where id=$1',[course.id])
      assert.equal(updated.status_publicacao,'pausado')
      result=updated.status_publicacao
     }
    } catch(e) { error=e }
    finally { await sql('ROLLBACK TO SAVEPOINT rpc_case');await sql('RELEASE SAVEPOINT rpc_case') }
    if(allowed) {
     assert.ifError(error)
     assert.notEqual(result,null,key(rpc)+' '+actor+' returned null')
    } else assert.equal(error?.code,'42501',key(rpc)+' '+actor+' expected 42501; got '+(error?.code||'success'))
    evidence.cases.push({rpc:key(rpc),actor,expected:allowed?'allow':'42501',observed:allowed?'allow':error.code})
    console.log('PASS RPC '+key(rpc)+' '+actor)
   }
  }
  for(const [actor,id,aal] of [['admin',admin,'aal2'],['operator',operator,'aal1']]) {
   await sql('SAVEPOINT isolation')
   try {
    await sql("select set_config('request.jwt.claims',$1,true)",[JSON.stringify({sub:id,role:'authenticated'})])
    await sql('SET LOCAL ROLE authenticated')
    const {rows:[s]}=await sql('select public.crm_consultar_minhas_sessoes() v')
    assert.equal(s.v.length,1);assert.equal(s.v[0].nivel_autenticacao,aal)
    const {rows:[r]}=await sql('select public.crm_listar_solicitacoes_reinicio_bot(100) v')
    const ids=r.v.map(x=>x.id)
    assert.ok(ids.includes(reqOp.id));assert.equal(ids.includes(req.id),actor==='admin')
    evidence.isolation.push({actor,sessions:true,restartRequests:true})
   } finally {await sql('ROLLBACK TO SAVEPOINT isolation');await sql('RELEASE SAVEPOINT isolation')}
  }
  assert.equal(evidence.cases.length,231)
  console.log('OK 33 assinaturas x 7 identidades = 231 cenarios')
 } finally {
  await sql('ROLLBACK')
  if(output)writeFileSync(output,JSON.stringify(evidence,null,2)+'\n')
 }
}
