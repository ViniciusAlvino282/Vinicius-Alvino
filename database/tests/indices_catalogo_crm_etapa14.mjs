import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const arquivo = new URL('../revisoes/indices_fk_candidatos.sql',import.meta.url)
const ddl = readFileSync(arquivo,'utf8')
const candidatos = [...ddl.matchAll(/create index if not exists "(\w+)" on "(\w+)"\."(\w+)" \("(\w+)"\);/g)]
  .map(([,indice,schema,tabela,coluna])=>({indice,tabela:schema+'.'+tabela,coluna}))
const tamanho=32000
const lote=2000
const id = (tipo,chave='n')=>`md5('etapa14-${tipo}-'||(${chave})::text)::uuid`

const alvos = {
  'public.cursos': [['id','nome','categoria_id'],[id('curso'),"'Curso sintético '||n",id('categoria','1+(n-1)%1000')]],
  'magika_private.auditoria_acessos': [
    ['id','administrador_id','usuario_alvo_id','perfil_anterior','perfil_novo','ativo_anterior','ativo_novo','justificativa'],
    [id('audit'),id('usuario','u'),id('usuario','1+u%1500'),"'operador'","'operador'",'true','false',"'Justificativa sintética'"]],
  'magika_private.auditoria_preferencias_usuario': [
    ['id','usuario_id','tema_novo','fonte_nova'],[id('preferencia'),id('usuario','u'),"'claro'","'normal'"]],
  'magika_private.solicitacoes_reinicio_bot': [
    ['id','bot_id','solicitante_id','justificativa','status','decidido_por','decisao_em'],
    [id('solicitacao'),id('bot','1+(n-1)%1000'),id('usuario','u'),"'Justificativa sintética'",
      "CASE WHEN n<=1000 AND n%5=0 THEN 'pendente_aprovacao' ELSE 'aprovada' END",
      'CASE WHEN n>1000 OR n%5<>0 THEN '+id('usuario','1+u%1500')+' END','CASE WHEN n>1000 OR n%5<>0 THEN now() END']],
  'public.curso_materiais': [
    ['id','curso_id','aula_id','titulo','tipo','url_externa'],
    [id('material'),id('curso','k'),'CASE WHEN n%5<>0 THEN '+id('aula','k')+' END',"'Material sintético'","'link'","'https://example.invalid/item'"]],
  'public.turma_encontros': [
    ['id','turma_id','aula_id','titulo','inicio_em'],
    [id('encontro'),id('turma','k'),'CASE WHEN n%5<>0 THEN '+id('aula','k')+' END',"'Encontro sintético'",'now()']],
  'public.pagamentos': [
    ['id','aluno_id','matricula_id','grupo_id','valor','status'],
    [id('pagamento'),id('aluno','j'),id('matricula','j'),
      'CASE WHEN n%5<>0 THEN '+id('grupo','j')+' END','100',"'pendente'"]],
  'public.periodos_acesso': [
    ['id','aluno_id','matricula_id','grupo_id','pagamento_id','inicio_em','termina_em'],
    [id('periodo'),id('aluno','j'),id('matricula','j'),id('grupo','j'),id('pagamento'),'now()', "now()+interval '30 days'"]],
  'public.notificacoes': [
    ['id','aluno_id','grupo_id','periodo_acesso_id','tipo','canal','chave_evento'],
    [id('notificacao'),id('aluno','j'),id('grupo','j'),'CASE WHEN n%5<>0 THEN '+id('periodo')+' END',
      "'mensagem_manual'","'whatsapp'","'etapa14-'||n"]],
  'public.operacoes_criacao_grupo_whatsapp': [
    ['id','turma_id','nome_grupo','primeiro_aluno_id','primeira_matricula_id','primeiro_pagamento_id','grupo_whatsapp_id','status'],
    [id('criacao'),id('turma','j'),"'Grupo sintético'",id('aluno','j'),id('matricula','j'),id('pagamento'),
      'CASE WHEN n%5<>0 THEN '+id('grupo','j')+' END',"'concluida'"]],
  'public.operacoes_grupo_whatsapp': [
    ['id','aluno_id','grupo_id','pagamento_id','acao','status','tipo_concessao','periodo_origem_id','periodo_base_id'],
    [id('operacao'),id('aluno','j'),id('grupo','j'), 'CASE WHEN n%2=0 THEN '+id('pagamento')+' END',
      "'adicionar'","'concluida'","CASE WHEN n%2=0 THEN 'renovacao' ELSE 'reinsercao' END",
      'CASE WHEN n%2=1 THEN '+id('periodo')+' END','CASE WHEN n%2=0 THEN '+id('periodo')+' END']]
}

function insercao(tabela,inicio,fim) {
  const [colunas,valores]=alvos[tabela]
  return `INSERT INTO ${tabela}(${colunas.join(',')})
    SELECT ${valores.join(',')} FROM (
      SELECT n,1+(n-1)%${tamanho} j,1+(n-1)%1600 k,1+(n-1)%1500 u
      FROM generate_series(${inicio},${fim}) n
    ) lote`
}

async function popular(client) {
  await client.query(`
    INSERT INTO auth.users(id) SELECT ${id('usuario')} FROM generate_series(1,1500)n;
    INSERT INTO public.bots(id,nome) SELECT ${id('bot')},'Bot sintético '||n FROM generate_series(1,1000)n;
    INSERT INTO public.curso_categorias(id,nome,slug)
      SELECT ${id('categoria')},'Categoria sintética '||n,'etapa14-'||n FROM generate_series(1,1000)n;
    ${insercao('public.cursos',1,tamanho)};
    INSERT INTO public.curso_modulos(id,curso_id,titulo)
      SELECT ${id('modulo')},${id('curso')},'Módulo sintético' FROM generate_series(1,1600)n;
    INSERT INTO public.curso_aulas(id,modulo_id,titulo)
      SELECT ${id('aula')},${id('modulo')},'Aula sintética' FROM generate_series(1,1600)n;
    INSERT INTO public.turmas(id,curso_id,nome)
      SELECT ${id('turma')},${id('curso')},'Turma sintética' FROM generate_series(1,${tamanho})n;
    INSERT INTO public.alunos(id,nome)
      SELECT ${id('aluno')},'Aluno sintético' FROM generate_series(1,${tamanho})n;
    INSERT INTO public.grupos_whatsapp(id,turma_id,nome)
      SELECT ${id('grupo')},${id('turma')},'Grupo sintético' FROM generate_series(1,${tamanho})n;
    INSERT INTO public.matriculas(id,aluno_id,curso_id,turma_id)
      SELECT ${id('matricula')},${id('aluno')},${id('curso')},${id('turma')}
      FROM generate_series(1,${tamanho})n;
  `)
  for (const tabela of Object.keys(alvos).slice(1)) {
    await client.query(insercao(tabela,1,tamanho))
  }
  await client.query('ANALYZE')
}

async function explicar(client, consulta,args) {
  const {rows} = await client.query('EXPLAIN (ANALYZE, BUFFERS, WAL, FORMAT JSON) '+consulta,args)
  return rows[0]['QUERY PLAN'][0]
}

function indicesUsados(plano) {
  return [plano['Index Name'],...(plano.Plans??[]).flatMap(indicesUsados)].filter(Boolean)
}

async function medirLeituras(client,amostras) {
  const resultados = []
  for (const c of candidatos) {
    const planos=[]
    for (const valor of amostras.get(c.indice)) {
      const r=await explicar(client,`SELECT id FROM ${c.tabela} WHERE ${c.coluna}=$1`,[valor])
      const p=r.Plan
      planos.push({tipo:p['Node Type'],indices:indicesUsados(p),linhas:p['Actual Rows'],
        blocos:p['Shared Hit Blocks']+p['Shared Read Blocks']})
    }
    resultados.push({indice:c.indice,planos})
  }
  return resultados
}

async function medirEscritas(client) {
  const resultados=[]
  await client.query('BEGIN')
  try {
    for (const tabela of Object.keys(alvos)) {
      const r=await explicar(client,insercao(tabela,tamanho+1,tamanho+lote))
      resultados.push({tabela,ms:r['Execution Time'],wal:r.Plan['WAL Bytes'],registros:r.Plan['WAL Records'],imagens:r.Plan['WAL FPI'],
        triggers:r.Triggers?.length??0})
    }
  } finally { await client.query('ROLLBACK') }
  return resultados
}

export async function prepararIndices(client) {
  assert.equal(candidatos.length,18)
  await popular(client)
  const amostras = new Map()
  for (const c of candidatos) {
    const {rows}=await client.query(`SELECT DISTINCT ${c.coluna} AS chave FROM ${c.tabela}
      WHERE ${c.coluna} IS NOT NULL ORDER BY chave OFFSET 137 LIMIT 3`)
    assert.equal(rows.length,3)
    amostras.set(c.indice,rows.map(r=>r.chave))
  }
  return amostras
}

export async function avaliarIndices(amostras,comClone) {
  const redundantes = [
    'idx_fk_notificacoes_periodo_acesso_id',
    'idx_fk_operacoes_grupo_whatsapp_periodo_base_id',
    'idx_fk_operacoes_grupo_whatsapp_periodo_origem_id',
    'idx_fk_pagamentos_grupo_id',
    'idx_fk_periodos_acesso_pagamento_id'
  ]
  const medir = (modo) => comClone(modo,async client=>{
    if (modo!=='base') await client.query(ddl)
    if (modo==='reduzido') {
      for (const c of candidatos.filter(c=>redundantes.includes(c.indice))) {
        await client.query('DROP INDEX '+c.tabela.split('.')[0]+'.'+c.indice)
      }
    }
    return {leitura:await medirLeituras(client,amostras),escrita:await medirEscritas(client)}
  })
  const {leitura:antes,escrita:escritaAntes}=await medir('base')
  const {leitura:depois,escrita:escritaDepois}=await medir('todos')
  const {leitura:reduzido,escrita:escritaReduzida}=await medir('reduzido')
  for (const indice of redundantes) {
    const base = antes.find(a=>a.indice===indice)
    const ampliado = depois.find(a=>a.indice===indice)
    assert.ok(base.planos.every(p=>p.indices.length>0))
    assert.deepEqual(base.planos.map(p=>p.blocos),ampliado.planos.map(p=>p.blocos))
  }
  const cardinalidades = resultados=>resultados.map(x=>x.planos.map(p=>p.linhas))
  assert.deepEqual(cardinalidades(antes),cardinalidades(depois))
  assert.deepEqual(cardinalidades(depois),cardinalidades(reduzido))
  const sum = (a,chave)=>a.reduce((t,x)=>t+x[chave],0)
  const resumo = antes.map((a,i)=>({
    indice:a.indice, antes:a.planos[0].tipo, depois:depois[i].planos[0].tipo,
    antesIndices:[...new Set(a.planos.flatMap(p=>p.indices))],
    depoisIndices:[...new Set(depois[i].planos.flatMap(p=>p.indices))],
    antesBlocos:sum(a.planos,'blocos'),depoisBlocos:sum(depois[i].planos,'blocos'),
    reduzidoBlocos:sum(reduzido[i].planos,'blocos')
  }))
  console.log(JSON.stringify({tamanho,lote,resumo,redundantes,escritaAntes,escritaDepois,escritaReduzida,
    total:{walAntes:sum(escritaAntes,'wal'),walDepois:sum(escritaDepois,'wal'),
      walReduzido:sum(escritaReduzida,'wal'),msAntes:sum(escritaAntes,'ms'),
      msDepois:sum(escritaDepois,'ms'),msReduzido:sum(escritaReduzida,'ms'),
      registrosAntes:sum(escritaAntes,'registros'),registrosDepois:sum(escritaDepois,'registros'),
      registrosReduzidos:sum(escritaReduzida,'registros')}},null,2))
}
