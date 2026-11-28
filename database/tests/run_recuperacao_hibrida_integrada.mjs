
import assert from 'node:assert/strict'
import { spawn, fork } from 'node:child_process'
import { once } from 'node:events'
import { createInterface } from 'node:readline'
import { randomBytes, randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { criarJournalCriacao } from '../../src/journalCriacaoGrupo.js'

const db = process.argv[2]
assert.match(db ?? '', /^magika_hibrida_[a-f0-9]{8}$/)
const pg = spawn('docker',['exec','-i','magika-postgres-auditoria','psql','-XAtq','-U','postgres','-d',db], {stdio:['pipe','pipe','pipe']})
const fim = once(pg,'close')
const linhas = createInterface({input:pg.stdout})[Symbol.asyncIterator]()
pg.stderr.resume()
const q = valor => valor === null ? 'null' : typeof valor === 'boolean' ? String(valor) :
  "'" + (typeof valor === 'object' ? JSON.stringify(valor) : String(valor)).replaceAll("'","''") + "'"
async function consultar(sql) {
  pg.stdin.write(sql + ';' + String.fromCharCode(10) + String.fromCharCode(92) + 'echo FIM :SQLSTATE' + String.fromCharCode(10))
  const valores=[]
  for (;;) {
    const linha = await linhas.next()
    assert.equal(linha.done,false)
    if (linha.value.startsWith('FIM ')) {
      const state=linha.value.slice(4)
      return {data:valores.length === 0 ? null : JSON.parse(valores.join(String.fromCharCode(10))), error:state === '00000' ? null : state}
    }
    valores.push(linha.value)
  }
}
async function ok(sql) {
  const r=await consultar(sql)
  assert.equal(r.error,null)
  return r.data
}
const tur='33333333-3333-4333-8333-333333333301'
const base=readFileSync(new URL('./correlacao_hibrida_criacao.sql',import.meta.url),'utf8').split('do $$', 2)[1]
const conta='491760009999@s.whatsapp.net'
const jid='120363000000007777@g.us'
const outroJid='120363000000007778@g.us'
const ambiente='PRODUCAO'
const chave=randomBytes(32).toString('hex')
const rpcNomes=new Set(['recuperar_jid_criacao_whatsapp','reconciliar_criacao_grupo_whatsapp','reconciliar_criacao_grupo_whatsapp_multipla'])
const tabelas=new Set(['operacoes_criacao_grupo_whatsapp','participantes_criacao_grupo_whatsapp'])

function clienteSQL() {
  async function somenteServiceRole(sql) {
    await ok('savepoint cliente; set local role service_role')
    const r=await consultar(sql)
    await ok((r.error ? 'rollback to savepoint cliente' : 'reset role') + '; release savepoint cliente')
    return r
  }
  return {
    from(tabela) {
      assert(tabelas.has(tabela))
      let colunas, coluna, id
      async function buscar(ordenar) {
        const sql='select ' + (ordenar ? "coalesce(json_agg(r),'[]')" : 'row_to_json(r)') +
          ' from (select '+colunas+' from public.'+tabela+' where '+coluna+'='+q(id)+
          (ordenar ? ' order by ordem' : '')+') r'
        return somenteServiceRole(sql)
      }
      const query={
        select(s){ assert.match(s,/^[a-z_,]+$/); colunas=s; return query },
        eq(c,v){ assert(['id','operacao_criacao_id'].includes(c)); coluna=c; id=v; return query },
        single(){return buscar(false)},
        order(){return buscar(true)}
      }
      return query
    },
    rpc(nome, parametros) {
      assert(rpcNomes.has(nome))
      return somenteServiceRole('select to_json(public.'+nome+'('+
        Object.entries(parametros).map(([k,v])=>k+' => '+q(v)).join(',')+'))')
    }
  }
}

const situacoes=[
  ['individual',1,1], ['multipla',2,2], ['renomeado',2,2],
  ['so_referencia',2,0], ['copia',2,0], ['adulterado',2,0], ['outro_ambiente',2,0],
  ['outra_conta',2,0], ['jid_divergente',2,0], ['outra_turma',2,0],
  ['sem_admin',2,0], ['parcial',2,1], ['ausentes',2,0], ['inconclusiva',2,0],
  ['inelegivel',2,0], ['telefone_alterado',2,0], ['reexecucao',2,2], ['interrupcao_cli',2,2], ['journal_copia',2,2], ['listagem_incompleta',2,0], ['efeito_tardio',2,0]
]


async function cli(contexto, diretorio, sock, interromper = false) {
  const auth=join(diretorio,'auth-ficticia')
  const pasta=join(diretorio,'journal-cli')
  await mkdir(auth,{recursive:true})
  const child=fork(fileURLToPath(new URL('../../src/recuperarCriacaoGrupo.js',import.meta.url)),[contexto.operacaoId],{
    execArgv:['--import',new URL('./loader_recuperacao_hibrida.mjs',import.meta.url).href],
    env:{...process.env,MAGIKA_TESTE_CLI:'SIM',WORKER_CRIACAO_MODE:'PRODUCAO',WA_RECUPERACAO_CONFIRMA:'SIM',
      WA_CONTA_AUTORIZADA:conta,WA_AUTH_DIR:auth,WA_CRIACAO_JOURNAL_DIR:pasta,WA_CRIACAO_JOURNAL_HMAC:chave,
      SUPABASE_URL:'http://127.0.0.1:1',SUPABASE_SECRET_KEY:'fixture-local'},
    stdio:['ignore','pipe','pipe','ipc']
  })
  const resultado=[]
  child.stdout.on('data',trecho=>resultado.push(trecho))
  const erros=[]
  child.stderr.on('data',trecho=>erros.push(trecho))
  const prazo=setTimeout(()=>child.kill(),15000)
  const encerrado=once(child,'close')
  let falha, interrompido
  child.on('message', async pedido => {
    try {
      let resposta
      if(pedido.tipo==='rpc') resposta=await contexto.supabase.rpc(pedido.nome,pedido.args)
      else if(pedido.tipo==='select') {
        const query=contexto.supabase.from(pedido.tabela).select(pedido.colunas).eq(...pedido.filtro)
        resposta=await (pedido.ordem?query.order(pedido.ordem):query.single())

      } else if(pedido.tipo==='metadata') {
        if(interromper) {
          interrompido=true
          child.kill('SIGKILL')
          return
        }
        resposta=await sock.groupMetadata(pedido.id)
      }
      else if(pedido.tipo==='listar') resposta=await sock.groupFetchAllParticipating()
      else { await sock.groupCreate(); throw new Error('Mutacao externa inesperada.') }
      child.send(resposta)
    } catch(erro) {falha=erro; child.kill()}
  })
  const [codigo]=await encerrado
  clearTimeout(prazo)
  if(falha) throw falha
  if(interromper) {
    assert.equal(interrompido,true)
    assert.notEqual(codigo,0)
    return { interrompido:'antes_da_resposta_de_metadados',pid:child.pid }
  }
  assert.equal(codigo,0,'Entrypoint CLI falhou: '+Buffer.concat(erros).toString().trim())
  return JSON.parse(Buffer.concat(resultado).toString())
}

async function executar([cenario,quantidade,esperados]) {
  await ok('begin')
  const diretorio=await mkdtemp(join(tmpdir(),'magika-recuperacao-fixture-'))
  try {
    for (const tabela of tabelas) {
      await ok('create policy fixture_bypass_leitura on public.'+tabela+' for select to service_role using (true)')
    }
    await ok('do $$'+base.trimEnd().replace(/;$/,''))
    const executor=randomUUID()
    const reserva=await ok(quantidade===1 ? 'select to_json(r) from public.reservar_criacao_grupo_whatsapp('+q(tur)+','+q(executor)+',240) r' :
      'select public.reservar_criacao_grupo_whatsapp_multipla('+q(tur)+','+q(executor)+',240,2)')
    assert.equal(reserva.status,'reserva_adquirida')
    const id=reserva.operacao_id
    const ref='7K4M9X2P8D6R3N5T'
    const nome='Curso simulado [MG-'+ref+']'
    const argumentos=[id,executor,reserva.lease_token].map(q).join(',')

    if(cenario==='individual') {
      const ocupado='123456789ABCDEFG'
      const valores=JSON.stringify({id:randomUUID(),status:'falha',worker_id:null,lease_token:null,lease_expires_at:null,
        referencia_criacao:ocupado,nome_enviado:'Fixture [MG-'+ocupado+']',conta_criacao:conta,ambiente_criacao:ambiente})
      await ok('insert into public.operacoes_criacao_grupo_whatsapp select (jsonb_populate_record(null::public.operacoes_criacao_grupo_whatsapp,to_jsonb(o) || '+q(valores)+'::jsonb)).* from public.operacoes_criacao_grupo_whatsapp o where id='+q(id))
      assert.equal(await ok('select to_json(public.preparar_correlacao_criacao_whatsapp('+argumentos+','+
        [ocupado,'Fixture [MG-'+ocupado+']',conta,ambiente].map(q).join(',')+'))'),'colisao')
      console.log(JSON.stringify({controle:'colisao',resultado:'colisao_antes_do_marcador'}))
    }
    assert.equal(await ok('select to_json(public.preparar_correlacao_criacao_whatsapp('+argumentos+','+[ref,nome,conta,ambiente].map(q).join(',')+'))'),'preparado')

    if(cenario==='individual') {
      const outro='123456789ABCDEGH'
      const preparar=(r,n)=>'select to_json(public.preparar_correlacao_criacao_whatsapp('+argumentos+','+
        [r,n,conta,ambiente].map(q).join(',')+'))'
      assert.equal(await ok(preparar(ref,nome)),'preparado')
      assert.equal(await ok(preparar(outro,'Fixture [MG-'+outro+']')),'bloqueado')
      await ok('savepoint referencia_imutavel')
      assert.equal((await consultar("update public.operacoes_criacao_grupo_whatsapp set referencia_criacao="+q(outro)+
        ",nome_enviado="+q('Fixture [MG-'+outro+']')+" where id="+q(id))).error,'P0001')
      await ok('rollback to savepoint referencia_imutavel; release savepoint referencia_imutavel')
      console.log(JSON.stringify({controle:'referencia',reenvio:'preparado',troca:'bloqueada'}))
    }
    assert.equal(await ok('select to_json(public.marcar_inicio_criacao_grupo_whatsapp('+argumentos+'))'),true)
    if (cenario==='jid_divergente') assert.equal(await ok('select to_json(public.registrar_grupo_criado_whatsapp('+argumentos+','+q(outroJid)+'))'),true)
    await ok("update public.operacoes_criacao_grupo_whatsapp set status='indeterminada',worker_id=null,lease_token=null,lease_expires_at=null where id="+q(id))
    const reservados=await ok(quantidade===1 ?
      "select json_build_array(json_build_object('aluno_id',primeiro_aluno_id,'jid',primeiro_jid_planejado)) from public.operacoes_criacao_grupo_whatsapp where id="+q(id) :
      "select json_agg(json_build_object('aluno_id',aluno_id,'jid',jid_planejado) order by ordem) from public.participantes_criacao_grupo_whatsapp where operacao_criacao_id="+q(id))
    if(cenario==='inelegivel') await ok("update public.matriculas set status='suspensa' where turma_id="+q(tur)+' and aluno_id='+q(reservados[0].aluno_id))
    if(cenario==='telefone_alterado') await ok("update public.alunos set telefone='+491760009998' where id="+q(reservados[0].aluno_id))
    if(cenario==='outra_turma') await ok("insert into public.grupos_whatsapp(nome,whatsapp_group_id,turma_id) select 'Fixture concorrente',"+q(jid)+",id from public.turmas where id<>"+q(tur)+" limit 1")
    const pasta=join(diretorio,'journal-cli')
    await mkdir(pasta)
    const journal=criarJournalCriacao({diretorio:pasta,ambiente,chave})
    const registro={operacaoId:id,turmaId:tur,referencia:ref,conta:cenario==='outra_conta'?'491760009997@s.whatsapp.net':conta,nome,jid}
    if(!['so_referencia','copia','listagem_incompleta','efeito_tardio'].includes(cenario)) {
      const gravador=cenario==='outro_ambiente'?criarJournalCriacao({diretorio:pasta,ambiente:'INTEGRACAO',chave}):journal
      await gravador.gravar(registro)
    }
    if(cenario==='adulterado') await writeFile(join(pasta,ambiente,id+'.json'),'{}')
    const presentes=cenario==='ausentes'?[]:cenario==='parcial'?reservados.slice(-1):reservados
    const participants=[{id:conta,admin:cenario==='sem_admin'?null:'admin'},...presentes.map(p=>({id:p.jid}))]
    const meta={id:jid,subject:cenario==='renomeado'?'Renomeado':nome,creation:1,
      addressingMode:cenario==='inconclusiva'?'lid':'pn',participants,size:participants.length}
    const candidatos=['copia','journal_copia'].includes(cenario)?{[jid]:meta,[outroJid]:{...meta,id:outroJid}}:{[jid]:meta}
    let chamadas=0, consultas=0, efeitoSimulado=false
    const sock={
      user:{id:conta},
      async groupFetchAllParticipating(){
        if(cenario==='efeito_tardio' && !efeitoSimulado) return {}
        return cenario==='listagem_incompleta'?{[jid]:{...meta,participants:[],size:meta.size}}:candidatos
      },
      async groupMetadata(g){consultas++; return candidatos[g]},
      async groupCreate(){chamadas++; assert.fail('groupCreate durante recuperacao')}
    }
    const contexto={supabase:clienteSQL(),operacaoId:id}

    if(cenario==='interrupcao_cli') {
      const interrompido=await cli(contexto,diretorio,sock,true)
      const antes=await ok("select json_build_object('status',status,'jid',whatsapp_group_jid,"+
        "'investigacoes',(select count(*) from public.investigacoes_criacao_whatsapp where operacao_id=o.id))"+
        " from public.operacoes_criacao_grupo_whatsapp o where id="+q(id))
      assert.deepEqual(antes,{status:'indeterminada',jid:null,investigacoes:0})
      console.log(JSON.stringify({cenario,...interrompido,antes}))
    }
    const resultado=await cli(contexto,diretorio,sock)

    let reenvio
    if(cenario==='efeito_tardio') {
      assert.equal(resultado.decisao,'sem_evidencia_determinante')
      efeitoSimulado=true
      reenvio=await cli(contexto,diretorio,sock)
      assert.equal(reenvio.decisao,'sem_evidencia_determinante')
      const nova=await ok('select public.reservar_criacao_grupo_whatsapp_multipla('+q(tur)+','+q(executor)+',240,2)')
      assert.equal(nova.status,'indeterminada')
      console.log(JSON.stringify({controle:'efeito_tardio',novaReserva:nova.status}))
    } else if(cenario==='reexecucao') reenvio=await cli(contexto,diretorio,sock)
    const estado=await ok("select json_build_object('status',o.status,'jid',o.whatsapp_group_jid,"+
      "'investigacoes',(select count(*) from public.investigacoes_criacao_whatsapp where operacao_id=o.id),"+
      "'grupos',(select count(*) from public.grupos_whatsapp g where g.id=o.grupo_whatsapp_id and g.autorizado),"+
      "'vinculos',(select count(*) from public.turmas_grupos_whatsapp t where t.turma_id=o.turma_id and t.ativo),"+
      "'periodos',(select count(*) from public.periodos_acesso p where p.grupo_id=o.grupo_whatsapp_id)) from public.operacoes_criacao_grupo_whatsapp o where id="+q(id))
    console.log(JSON.stringify({cenario,resultado,reenvio,chamadas,consultas,estado}))
    assert.equal(chamadas,0)
    assert.equal(estado.investigacoes,reenvio?2:1)
    assert.equal(estado.periodos,cenario==='individual'?0:esperados)
    assert.equal(estado.grupos,Number(esperados>0))
    assert.equal(estado.vinculos,Number(esperados>0))
    assert.equal(estado.status,esperados?'concluida':'indeterminada')
    const semJid=['so_referencia','copia','adulterado','outro_ambiente','outra_conta','outra_turma','listagem_incompleta','efeito_tardio'].includes(cenario)

    assert.equal(estado.jid,semJid?null:cenario==='jid_divergente'?outroJid:jid)
    if(cenario==='sem_admin') {
      assert.equal(await ok('select to_json(public.registrar_grupo_criado_whatsapp('+argumentos+','+q(outroJid)+'))'),false)
      console.log(JSON.stringify({controle:'worker_antigo',resultado:'registro_divergente_recusado'}))
    }
  } finally {
    await ok('rollback')
    await rm(diretorio,{recursive:true,force:true})
  }
}
let falhas=0
try {
  for (const situacao of situacoes) {
    try {await executar(situacao)}
    catch (erro) {falhas++; console.error(situacao[0]+': '+erro.message)}
  }
} finally {
  pg.stdin.end()
  await fim
}
assert.equal(falhas,0)
