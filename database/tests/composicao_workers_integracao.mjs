import assert from 'node:assert/strict'
import { randomBytes, randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { createServer } from 'node:http'
import { executarCriacaoIntegracao, recuperarCriacaoIntegracao } from '../../src/workerCriacaoGrupos.js'
import { executarInclusaoIntegracao } from '../../src/workerInclusaoGrupos.js'
import { executarRemocaoIntegracao } from '../../src/workerGrupos.js'
import { executarNotificacoesIntegracao } from '../../src/worker.js'
import { comClienteIntegracao, executarControleIntegracao } from '../../src/controleIntegracao.js'
import { criarTransporteWhatsAppSimulado } from '../../src/transporteWhatsAppSimulado.js'
import { confirmarWorkerIntegracao } from '../../src/workersIntegracao.js'

const tabelas = new Set([
  'reservar_criacao_grupo_whatsapp_integracao','validar_primeiro_aluno_criacao_grupo_whatsapp_integracao',
  'reivindicar_inclusao_integracao','reivindicar_remocao_integracao','reivindicar_notificacoes_integracao',
  'processar_acessos_vencidos_integracao'
])
const escalares = new Set([
  'verificar_execucao_integracao','criar_execucao_integracao','autorizar_executor_integracao',
  'provisionar_fixture_integracao','previsualizar_limpeza_integracao','solicitar_encerramento_integracao','limpar_fixture_integracao',
  'reservar_criacao_grupo_whatsapp_multipla_integracao','preparar_correlacao_criacao_whatsapp_integracao',
  'marcar_inicio_criacao_grupo_whatsapp_integracao','marcar_falha_criacao_grupo_whatsapp_integracao',
  'marcar_indeterminada_criacao_integracao','registrar_grupo_criado_integracao','localizar_efeito_criacao_integracao',
  'recuperar_jid_criacao_integracao','reconciliar_criacao_integracao','reconciliar_inclusao_integracao',
  'reconciliar_remocao_integracao','transicionar_inclusao_integracao','transicionar_remocao_integracao',
  'transicionar_notificacao_integracao','finalizar_inclusao_integracao','finalizar_remocao_integracao',
  'proxima_compensacao_integracao'
])

const literal = valor => {
  if (valor === null) return 'null'
  if (typeof valor === 'number' && Number.isSafeInteger(valor)) return String(valor)
  assert.equal(typeof valor,'string')
  return "'" + valor.replaceAll("'","''") + "'"
}
const ambiente = email => ({
  SUPABASE_URL:'http://127.0.0.1:54321', INTEGRACAO_ORIGEM_AUTORIZADA:'http://127.0.0.1:54321', SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',
  INTEGRACAO_AUTH_EMAIL:email, INTEGRACAO_AUTH_PASSWORD:'fixture-local', INTEGRACAO_CONFIRMADA:'SIM'
})

export async function validarComposicaoWorkers({ consulta, administrador, titular, diretorio, iniciar, encerrar, verificarRevogacao, verificarInicioCriacao, configurarBot, verificarRecuperacaoIntegral }) {
  const admin = ambiente('admin@fixture.invalid')
  const executor = ambiente('executor@fixture.invalid')
  let aposMarcadorRemocao
  let operacaoRevogacao
  let perderRespostaDoInicio
  // Ponte exclusiva deste ensaio. O SQL continua aplicando as ACLs e a identidade do papel dedicado.
  const carregar = async () => (_url,_key,opcoes) => {
    assert.equal(opcoes.auth.persistSession,false)
    let ator
    return {
      auth: {
        async signInWithPassword({ email }) {
          ator = email === admin.INTEGRACAO_AUTH_EMAIL ? administrador : titular
          return { data: { session: {}, user: { id: ator } } }
        },
        async signOut() { ator = null }
      },
      async rpc(nome,parametros) {
        assert.ok(ator && (tabelas.has(nome) || escalares.has(nome)), 'RPC fora do contrato de teste.')
        const argumentos = Object.entries(parametros).map(([chave,valor]) => {
          assert.match(chave,/^p_[a-z_]+$/)
          return chave+' => '+literal(valor)
        }).join(',')
        const chamada = `public.${nome}(${argumentos})`
        const expressao = tabelas.has(nome) ? `select coalesce(json_agg(x),'[]') from ${chamada} x;`
          : `select coalesce(to_jsonb(${chamada}),'null'::jsonb);`
        if (nome==='marcar_inicio_criacao_grupo_whatsapp_integracao' && ator===titular) {
          const cenario={administrador,titular,execucaoId:parametros.p_execucao_id,parametros,nome,fase:'iniciar criacao'}
          await verificarRevogacao(cenario)
          const data=await verificarInicioCriacao(cenario)
          if (parametros.p_execucao_id===perderRespostaDoInicio) throw Error('Resposta do marcador perdida apos COMMIT')
          return {data}
        }
        if (operacaoRevogacao && parametros.p_operacao_id===operacaoRevogacao && ator===titular) {
          const fase=nome==='reivindicar_inclusao_integracao' ? 'reivindicar'
            : nome==='transicionar_inclusao_integracao' ? parametros.p_fase : null
          if (['reivindicar','autorizar','iniciar'].includes(fase)) {
            await verificarRevogacao({administrador,titular,execucaoId:parametros.p_execucao_id,parametros,nome,fase})
          }
        }
        try {
          const data = JSON.parse(consulta(`set role magika_integracao;
            set request.jwt.claims = ${literal(JSON.stringify({ sub:ator,role:'magika_integracao' }))};
            ${expressao}`))
          if (nome === 'transicionar_remocao_integracao' && parametros.p_fase === 'iniciar' && data === true) {
            aposMarcadorRemocao?.()
          }
          return { data }
        } catch {
          return { error: { message:'RPC recusada na ponte local.' } }
        }
      }
    }
  }
  const namespaceId = consulta('select id from integracao_privada.namespace_simulacao;')
  const controle = (acao,execucaoId,...args) => executarControleIntegracao([acao,execucaoId,...args],admin,carregar)
  const confirmar = (tipo,execucaoId,r) => confirmarWorkerIntegracao(tipo,{
    ambiente:admin,execucaoId,operacaoId:r.operacaoId,observacaoId:r.observacaoId
  },carregar)
  // Negativas sobre a operação correta e uma prova realmente produzida pelo simulador.
  const snapshotOperacao = (execucaoId,operacaoId) => consulta(`select to_jsonb(o) from public.operacoes_grupo_whatsapp o
    where id='${operacaoId}' and execucao_integracao_id='${execucaoId}';`)
  const snapshotEfeitos = execucaoId => consulta(`select jsonb_build_object(
    'operacoes',(select coalesce(jsonb_agg(to_jsonb(o) order by o.id),'[]'::jsonb) from public.operacoes_grupo_whatsapp o where execucao_integracao_id='${execucaoId}'),
    'periodos',(select coalesce(jsonb_agg(to_jsonb(p) order by p.id),'[]'::jsonb) from public.periodos_acesso p where execucao_integracao_id='${execucaoId}'),
    'participacoes',(select coalesce(jsonb_agg(to_jsonb(p) order by to_jsonb(p)::text),'[]'::jsonb) from public.participacoes_grupo p where execucao_integracao_id='${execucaoId}'),
    'efeitos',(select coalesce(jsonb_agg(to_jsonb(e) order by to_jsonb(e)::text),'[]'::jsonb) from integracao_privada.efeitos_mudanca_simulada e where operacao_id in (select id from public.operacoes_grupo_whatsapp where execucao_integracao_id='${execucaoId}'))
  );`)
  const verificarNegativas = async (tipo,execucaoId,r,provaAlheia) => {
    assert.match(r.operacaoId,/^[a-f0-9-]{36}$/)
    assert.match(r.observacaoId,/^[a-f0-9-]{36}$/)
    const antes=snapshotOperacao(execucaoId,r.operacaoId)
    assert.ok(antes)
    const operacao=JSON.parse(antes)
    assert.equal(operacao.acao,tipo==='inclusao'?'adicionar':'remover')
    assert.equal(operacao.execucao_integracao_id,execucaoId)
    const efeitosAntes=snapshotEfeitos(execucaoId)
    const confirmarComo = (ambiente,escopo,observacaoId) => confirmarWorkerIntegracao(tipo,{
      ambiente,execucaoId:escopo,operacaoId:r.operacaoId,observacaoId
    },carregar)
    await assert.rejects(confirmarComo(executor,execucaoId,r.observacaoId),/RPC restrita recusada/)
    await assert.rejects(confirmarComo(admin,randomUUID(),r.observacaoId),/RPC restrita recusada/)
    assert.equal(await confirmarComo(admin,execucaoId,randomUUID()),'indeterminada')
    if(provaAlheia) {
      assert.notEqual(provaAlheia,r.observacaoId)
      assert.equal(await confirmarComo(admin,execucaoId,provaAlheia),'indeterminada')
    }
    assert.equal(snapshotOperacao(execucaoId,r.operacaoId),antes,'Negativas alteraram operação')
    assert.equal(snapshotEfeitos(execucaoId),efeitosAntes,'Negativas alteraram efeitos persistidos')
    // Simular perda do retorno da confirmacao apos COMMIT, sem repetir a mutacao.
    // A ponte executa psql em conexao independente; a resposta da primeira RPC e descartada.
    const confirmarSemRetorno=async()=> {
      const resultado=await confirmarComo(admin,execucaoId,r.observacaoId)
      assert.equal(resultado,'concluida')
      throw new Error('Resposta da confirmacao perdida apos COMMIT')
    }
    await assert.rejects(confirmarSemRetorno(),/Resposta da confirmacao perdida/)
    const persistida=snapshotOperacao(execucaoId,r.operacaoId)
    assert.equal(JSON.parse(persistida).status,'concluida')
    const depois=snapshotEfeitos(execucaoId)
    assert.equal(await confirmarComo(admin,execucaoId,r.observacaoId),'concluida')
    assert.equal(snapshotOperacao(execucaoId,r.operacaoId),persistida)
    assert.equal(snapshotEfeitos(execucaoId),depois)
    const efeitosAntesLista=JSON.parse(efeitosAntes).efeitos
    assert.deepEqual(JSON.parse(depois).efeitos,efeitosAntesLista,'Confirmacao repetiu efeito externo')
    console.log('OK reconciliacao '+tipo+' apos perda de retorno do COMMIT, sem novo efeito externo')

  }
  const processarVencidos = execucaoId => comClienteIntegracao(executor, async cliente => {
    const r = await cliente.rpc('processar_acessos_vencidos_integracao',{ p_execucao_id:execucaoId })
    assert.equal(r.error,undefined)
    return r.data
  },carregar)

  for (const maxParticipantes of [1,2]) {
    const execucaoId = randomUUID()
    await controle('criar',execucaoId,'Fixture composição de workers')
    const recibo = await controle('provisionar',execucaoId)
    assert.equal(recibo.status,'provisionada')
    configurarBot(execucaoId)
    await assert.rejects(executarInclusaoIntegracao({ ambiente:executor,execucaoId,operacaoId:randomUUID(),
      transporte:{ porta:1,token:randomBytes(32).toString('hex') } },carregar),/RPC restrita recusada/)
    await controle('autorizar',execucaoId,titular,new Date(Date.now()+900_000).toISOString())
    const adicionarAluno = () => JSON.parse(consulta(`
      with aluno as (
        insert into public.alunos(nome,telefone,execucao_integracao_id)
          values ('Aluno worker adicional','+558191006660','${execucaoId}') returning id
      ), matricula as (
        insert into public.matriculas(aluno_id,curso_id,turma_id,produto_id,status,execucao_integracao_id)
          select aluno.id,'${recibo.curso_id}','${recibo.turma_id}','${recibo.produto_id}','solicitada','${execucaoId}' from aluno
          returning id,aluno_id
      ), pagamento as (
        insert into public.pagamentos(aluno_id,matricula_id,produto_id,valor,status,execucao_integracao_id)
          select aluno_id,id,'${recibo.produto_id}',1,'aprovado','${execucaoId}' from matricula
          returning id,aluno_id
      ) select to_jsonb(pagamento) from pagamento;
    `))
    if (maxParticipantes===2) adicionarAluno()
    const transporte = await iniciar(execucaoId)
    try {
      const trabalho = { ambiente:executor,execucaoId,transporte }
      await assert.rejects(executarInclusaoIntegracao({ ...trabalho,ambiente:admin,operacaoId:randomUUID() },
        carregar),/RPC restrita recusada/)
      const journal = { diretorio,namespaceId,chave:randomBytes(32).toString('hex'),conta:'491760000000@s.whatsapp.net' }
      const r = await executarCriacaoIntegracao({
        ...trabalho,turmaId:recibo.turma_id,maxParticipantes,journal
      },carregar)
      assert.equal(r.status,'indeterminada')
      const recuperado = await recuperarCriacaoIntegracao({...trabalho,operacaoId:r.operacaoId,journal},carregar)
      assert.equal(recuperado.efeito.eventoId,r.eventoId)
      assert.equal(await confirmar('criacao',execucaoId,r),'confirmado')
      assert.equal(await confirmar('criacao',execucaoId,r),'confirmado')
      assert.equal(consulta(`select tentativas_externas from public.operacoes_criacao_grupo_whatsapp where id='${r.operacaoId}'`),'1')
      if (maxParticipantes===1) {
        const opPagamento = pagamento => consulta(`select id from public.operacoes_grupo_whatsapp
          where execucao_integracao_id='${execucaoId}' and pagamento_id='${pagamento}' and acao='adicionar';`)
        const incluir = async parametros => {
          const mutacao = await executarInclusaoIntegracao({...trabalho,...parametros},carregar)
          assert.equal(mutacao.status,'indeterminada')
          await verificarNegativas('inclusao',execucaoId,mutacao)
          assert.equal(await confirmar('inclusao',execucaoId,mutacao),'concluida')
          const concluida=snapshotOperacao(execucaoId,mutacao.operacaoId)
          assert.equal(await confirmar('inclusao',execucaoId,mutacao),'concluida')
          assert.equal(snapshotOperacao(execucaoId,mutacao.operacaoId),concluida)
          return mutacao
        }
        assert.equal(consulta(`select status from public.matriculas where id='${recibo.matricula_id}';`),'ativa')
        const primeiraInclusao=await incluir({ operacaoId: opPagamento(recibo.pagamento_id) })
        const inclusaoPosterior = opPagamento(adicionarAluno().id)
        operacaoRevogacao = inclusaoPosterior
        let falhaProxy
        const proxy = createServer(async (req,res) => {
          try {
            const retorno = await fetch(`http://127.0.0.1:${transporte.porta}${req.url}`, {
              method:'POST',headers:{ authorization:req.headers.authorization }, signal:AbortSignal.timeout(7000)
            })
            const dados = Buffer.from(await retorno.arrayBuffer())
            if (req.url.endsWith('/adicionar')) {
              assert.equal(retorno.status,200)
              res.destroy()
            } else {
              res.writeHead(retorno.status,{ 'content-type':'application/json' })
              res.end(dados)
            }
          } catch (erro) {
            falhaProxy = erro
            res.destroy()
          }
        })
        proxy.listen(0,'127.0.0.1')
        await once(proxy,'listening')
        try {
          const interrompida = await executarInclusaoIntegracao({ ...trabalho,operacaoId:inclusaoPosterior,
            transporte:{ ...transporte,porta:proxy.address().port } },carregar)
          if (falhaProxy) throw falhaProxy
          assert.equal(interrompida.status,'indeterminada')
          assert.equal(consulta(`select count(*) from integracao_privada.efeitos_mudanca_simulada
            where operacao_id='${inclusaoPosterior}';`),'1')
          await verificarRecuperacaoIntegral(execucaoId)
          await encerrar()
          trabalho.transporte = await iniciar(execucaoId)
          const prova = await criarTransporteWhatsAppSimulado(trabalho.transporte).observar(execucaoId,inclusaoPosterior)
          const recuperada={ ...interrompida,observacaoId:prova.observacaoId }
          await verificarNegativas('inclusao',execucaoId,recuperada,primeiraInclusao.observacaoId)
          assert.equal(await confirmar('inclusao',execucaoId,recuperada),'concluida')
          console.log('OK efeito de inclusao preservado apos perda de resposta e reinicio do transporte')
        } finally {
          operacaoRevogacao = undefined
          proxy.closeAllConnections()
          await new Promise(resolve=>proxy.close(resolve))
        }
        const grupo = consulta(`select id from public.grupos_whatsapp where whatsapp_group_id='${r.grupoJid}';`)
        const produto = consulta(`insert into public.produtos(curso_id,turma_id,nome,tipo,duracao_dias,execucao_integracao_id)
          values ('${recibo.curso_id}','${recibo.turma_id}','Renovação worker','periodo_acesso',3,'${execucaoId}') returning id;`)
        const aprovar = () => {
          const pagamento = consulta(`insert into public.pagamentos(aluno_id,grupo_id,produto_id,valor,status,execucao_integracao_id)
            values ('${recibo.aluno_id}','${grupo}','${produto}',1,'pendente','${execucaoId}') returning id;`)
          assert.equal(opPagamento(pagamento),'','Pagamento pendente gerou operacao de inclusao')
          consulta(`update public.pagamentos set status='aprovado' where id='${pagamento}';`)
          const operacao = opPagamento(pagamento)
          assert.match(operacao,/^[a-f0-9-]{36}$/)
          consulta(`update public.pagamentos set status='aprovado' where id='${pagamento}';`)
          assert.equal(opPagamento(pagamento),operacao,'Repeticao da aprovacao duplicou a operacao')
          return pagamento
        }
        const renovacao = aprovar()
        assert.equal(consulta(`select periodo_base_id is not null from public.operacoes_grupo_whatsapp where pagamento_id='${renovacao}';`),'t')
        await incluir({ operacaoId: opPagamento(renovacao) })
        consulta(`update public.periodos_acesso set inicio_em=inicio_em-interval '120 days',termina_em=termina_em-interval '120 days'
          where execucao_integracao_id='${execucaoId}' and aluno_id='${recibo.aluno_id}';`)
        await processarVencidos(execucaoId)
        const remover = consulta(`select id from public.operacoes_grupo_whatsapp where execucao_integracao_id='${execucaoId}'
          and aluno_id='${recibo.aluno_id}' and acao='remover' and status='pendente';`)
        assert.match(remover,/^[a-f0-9-]{36}$/)
        await processarVencidos(execucaoId)
        assert.equal(consulta(`select count(*) from public.operacoes_grupo_whatsapp where execucao_integracao_id='${execucaoId}'
          and aluno_id='${recibo.aluno_id}' and acao='remover' and status='pendente';`),'1')
        const periodosAnteriores = () => JSON.parse(consulta(`select jsonb_agg(to_jsonb(p) order by p.id)
          from public.periodos_acesso p where pagamento_id in ('${recibo.pagamento_id}','${renovacao}');`))
        const historico = periodosAnteriores()
        assert.equal(historico.length,2)
        assert.ok(historico.some(periodo=>periodo.status==='vencido'))
        let pagamentoNovo
        aposMarcadorRemocao = () => { pagamentoNovo = aprovar() }
        const removida = await executarRemocaoIntegracao({...trabalho,operacaoId:remover},carregar)
        aposMarcadorRemocao = undefined
        assert.equal(removida.status,'indeterminada')
        assert.ok(pagamentoNovo)
        await verificarNegativas('remocao',execucaoId,removida,primeiraInclusao.observacaoId)
        assert.equal(await confirmar('remocao',execucaoId,removida),'concluida')
        const concluida=snapshotOperacao(execucaoId,removida.operacaoId)
        assert.equal(await confirmar('remocao',execucaoId,removida),'concluida')
        assert.equal(snapshotOperacao(execucaoId,removida.operacaoId),concluida)
        await incluir({ compensacao:true })
        assert.equal(consulta(`select count(*) from public.periodos_acesso where pagamento_id='${pagamentoNovo}';`),'1')
        assert.deepEqual(periodosAnteriores(),historico,'Compensacao alterou os periodos anteriores')
        assert.equal(consulta(`select count(*) from public.pagamentos
          where id in ('${recibo.pagamento_id}','${renovacao}','${pagamentoNovo}') and status='aprovado';`),'3')
        console.log('OK pagamento pendente/aprovado, matricula, concessao, renovacao e vencimento com historico e replay')
        consulta(`insert into public.notificacoes(aluno_id,tipo,canal,status,chave_evento,mensagem,execucao_integracao_id)
          values ('${recibo.aluno_id}','mensagem_manual','whatsapp','pendente',gen_random_uuid()::text,'Fixture','${execucaoId}');`)
        const notificacoes = await executarNotificacoesIntegracao({ ambiente:executor,execucaoId,limite:50 },carregar)
        assert.ok(notificacoes.enviadas>=1)
      } else {
        const periodo = JSON.parse(consulta(`select to_jsonb(p) from public.periodos_acesso p
          where execucao_integracao_id='${execucaoId}' and aluno_id='${recibo.aluno_id}';`))
        consulta(`update public.periodos_acesso set inicio_em=inicio_em-interval '120 days',
          termina_em=termina_em-interval '120 days' where id='${periodo.id}';`)
        await processarVencidos(execucaoId)
        const operacaoId = consulta(`select id from public.operacoes_grupo_whatsapp where execucao_integracao_id='${execucaoId}'
          and aluno_id='${recibo.aluno_id}' and acao='remover' and status='pendente';`)
        // Estado controlado já aprovado. A fixture restaura a vigência depois do marcador.
        aposMarcadorRemocao = () => consulta(`update public.periodos_acesso set status='ativo',
          inicio_em=${literal(periodo.inicio_em)},termina_em=${literal(periodo.termina_em)} where id='${periodo.id}';`)
        const removida = await executarRemocaoIntegracao({...trabalho,operacaoId},carregar)
        aposMarcadorRemocao = undefined
        assert.equal(await confirmar('remocao',execucaoId,removida),'concluida')
        const reposicao = await executarInclusaoIntegracao({...trabalho,compensacao:true},carregar)
        assert.equal(await confirmar('inclusao',execucaoId,reposicao),'concluida')
        assert.equal(consulta(`select count(*) from public.periodos_acesso where aluno_id='${recibo.aluno_id}'
          and execucao_integracao_id='${execucaoId}';`),'1')
        assert.equal(consulta(`select p.termina_em=${literal(periodo.termina_em)} from public.periodos_acesso p
          where p.id='${periodo.id}';`),'t')
        console.log('Reinserção compensatória pelos workers preservou período e vencimento em estado controlado.')
      }
      assert.equal(await controle('encerrar',execucaoId),true)
      assert.equal((await controle('previsualizar-limpeza',execucaoId)).permitida,true)
      assert.equal((await controle('limpar-fixture',execucaoId)).status,'encerrada')
    } finally {
      await encerrar()
    }
  }

  const execucaoInterrompida=randomUUID()
  await controle('criar',execucaoInterrompida,'Fixture perda de resposta do marcador de criação')
  const recibo=await controle('provisionar',execucaoInterrompida)
  assert.equal(recibo.status,'provisionada')
  configurarBot(execucaoInterrompida)
  await controle('autorizar',execucaoInterrompida,titular,new Date(Date.now()+900_000).toISOString())
  const parametros={ambiente:executor,execucaoId:execucaoInterrompida,turmaId:recibo.turma_id,
    transporte:await iniciar(execucaoInterrompida),journal:{diretorio,namespaceId,chave:randomBytes(32).toString('hex'),conta:'491760000000@s.whatsapp.net'}}
  try {
    perderRespostaDoInicio=execucaoInterrompida
    const interrompida=await executarCriacaoIntegracao(parametros,carregar)
    perderRespostaDoInicio=undefined
    assert.equal(interrompida.status,'indeterminada')
    assert.match(interrompida.operacaoId,/^[0-9a-f-]{36}$/)
    const situacao=()=>JSON.parse(consulta(`select jsonb_build_object('status',o.status,'tentativas',o.tentativas_externas,
      'efeitos',(select count(*) from integracao_privada.efeitos_criacao_simulada e where e.operacao_id=o.id))
      from public.operacoes_criacao_grupo_whatsapp o where o.id='${interrompida.operacaoId}'`))
    assert.deepEqual(situacao(),{status:'indeterminada',tentativas:1,efeitos:0})
    await encerrar()
    parametros.transporte=await iniciar(execucaoInterrompida)
    assert.equal((await executarCriacaoIntegracao(parametros,carregar)).status,'indeterminada')
    const recuperacao=await recuperarCriacaoIntegracao({...parametros,operacaoId:interrompida.operacaoId},carregar)
    assert.deepEqual(recuperacao,{status:'prova_indisponivel'})
    assert.equal(await confirmar('criacao',execucaoInterrompida,{...interrompida,observacaoId:randomUUID()}),'indeterminada')
    assert.deepEqual(situacao(),{status:'indeterminada',tentativas:1,efeitos:0})
    assert.equal(await controle('encerrar',execucaoInterrompida),true)
    assert.equal((await controle('previsualizar-limpeza',execucaoInterrompida)).permitida,false)
    console.log('OK criacao interrompida apos COMMIT: uma tentativa, nenhum efeito e reconciliacao inconclusiva preservada')
  } finally {await encerrar()}
  console.log('Composição dos entrypoints validada com Auth em ponte de testes, transporte persistente e SQL restrito.')
  return execucaoInterrompida
}
