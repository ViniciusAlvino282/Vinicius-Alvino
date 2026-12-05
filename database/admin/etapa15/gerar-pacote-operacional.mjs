// Pacote operacional offline. Nao executa SQL nem abre conexoes.
import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'
import {readFileSync,mkdirSync,writeFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {pathToFileURL} from 'node:url'
import {migrations,sqlAtomico} from '../../tests/ensaiar_candidato_workers_etapa15.mjs'
import {migrationsIntegracao,isolamentoCrm,isolamentoConsultas} from '../../tests/trilha_integracao_etapa15.mjs'
const root=new URL('../../../',import.meta.url)
export const bloqueio="DO $$ BEGIN RAISE EXCEPTION 'PACOTE OPERACIONAL BLOQUEADO: exige autorizacao e preflight externo'; END $$;"
const hash=s=>createHash('sha256').update(s).digest('hex')
export const migrationsM08=[
 'database/migrations/20261205080000_marcos_notificacao_gerenciamento.sql',
 'database/migrations/20261205090000_marcos_notificacao_programacao.sql',
 'database/migrations/20261205100000_marcos_notificacao_operacao.sql'
]
const segurancaM08='database/admin/etapa15/candidata-seguranca-aplicar.sql'
const aclM08='database/admin/etapa15/privilegios-pos-h1-m08.sql'
const posM08='database/admin/etapa15/verificar-pacote-m08.sql'
const reversaoM08='database/admin/etapa15/reverter-operacao-marcos-m08.sql'
function comporGeradorComModelos(){
 const fonte='database/admin/catalogo-crm-20261201/functions-09.json'
 const path='gerado/recompor-gerador-pos-h1-m08.sql'
 const base=JSON.parse(readFileSync(new URL(fonte,root),'utf8')).find(f=>f.proname==='gerar_notificacoes_automaticas').definition
 const origemH1='database/migrations/20261127052632_protege_consumidores_notificacoes_operacionais.sql'
 const h1=readFileSync(new URL(origemH1,root),'utf8').replace(/\r\n/g,'\n')
 const prosrc=h1.split('FUNCTION public.gerar_notificacoes_automaticas()')[1].split('$function$')[1]
 assert.ok(prosrc.includes('execucao_integracao_id is null'))
 const md5=createHash('md5').update(prosrc).digest('hex')
 const filtros=[['where pa.status = \'ativo\'','where pa.execucao_integracao_id is null and pa.status = \'ativo\''],
  ['where pa.status = \'vencido\'','where pa.execucao_integracao_id is null and pa.status = \'vencido\''],
  ['where pg.status = \'remocao_pendente\'','where pg.execucao_integracao_id is null and pg.status = \'remocao_pendente\'']]
 let definicao=base.replace(/\r\n/g,'\n').trim()
 for(const [a,b] of filtros){assert.equal(definicao.split(a).length,2);definicao=definicao.replace(a,b)}
 const corpo='DO $preservar_modelos$ BEGIN\n'+
  " IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.gerar_notificacoes_automaticas()'::regprocedure) IS DISTINCT FROM '"+md5+"' THEN\n"+
  "  RAISE EXCEPTION 'Gerador da composição H1 divergente'; END IF;\n"+
  ' EXECUTE $definicao_m08$\n'+definicao+'\n$definicao_m08$;\nEND $preservar_modelos$;\n'
 return {path,sha256:hash('BEGIN;\n'+corpo+'COMMIT;\n'),corpo,fontes:[fonte,origemH1]}
}
export function gerarPacote({incluirPoliticaTentativas=false,incluirComposicaoH1=false,incluirM08=false}={}){
 assert.equal(migrations.length,11)
 assert.equal(new Set(migrations).size,11)
 assert.ok(!(incluirPoliticaTentativas&&incluirComposicaoH1),'Variantes incompatíveis')
 assert.ok(!incluirM08||incluirComposicaoH1,'M08 exige a cadeia H1 completa para este pacote')
 const caminhos=migrations.map(nome=>'database/migrations/'+nome+'.sql')
 if(incluirComposicaoH1) caminhos.push(migrationsIntegracao[0],isolamentoCrm,...migrationsIntegracao.slice(1),isolamentoConsultas,
  'database/admin/etapa15/candidata-identidade-worker.sql',
  'database/admin/etapa15/candidata-identidade-escopo-composto.sql',
  'database/admin/etapa15/candidata-consulta-tentativas-esgotadas.sql',
  'database/admin/etapa15/candidata-tentativas-criacao-h1.sql',
  'database/admin/etapa15/candidata-rpc-workers-operacionais.sql')
 if(incluirPoliticaTentativas)caminhos.push('database/admin/etapa15/candidata-limite-tentativas-aplicar.sql')
 if(incluirM08)caminhos.push(...migrationsM08,segurancaM08,aclM08,posM08)
 if(incluirM08)caminhos.unshift('database/admin/etapa15/precondicoes-pacote-m08.sql')
 const entradas=caminhos.map(path=>{
  const arquivo=readFileSync(new URL(path,root))
  const raw=incluirComposicaoH1?Buffer.from(arquivo.toString('utf8').replace(/\r\n/g,'\n')):arquivo
  const atomico=sqlAtomico(raw.toString('utf8'))
  assert.ok(atomico.startsWith('BEGIN;\n')&&atomico.endsWith('COMMIT;\n'))
  return {path,sha256:hash(raw),corpo:atomico.slice(7,-8)}
 })
 if(incluirM08)entradas.splice(entradas.findIndex(e=>e.path===migrationsM08[0]),0,comporGeradorComModelos())
 const preflight=readFileSync(new URL('./preflight-contratos-workers.sql',import.meta.url),'utf8')
 const separador=incluirComposicaoH1?'\nSET LOCAL search_path TO DEFAULT;\n':'\n'
 const sql='BEGIN;\n'+bloqueio+'\nSET LOCAL lock_timeout = \'5s\';\nSET LOCAL statement_timeout = \'120s\';\n'+entradas.map(e=>'\n-- '+e.path+'\n'+e.corpo).join(separador)+'\nDO $check$ BEGIN IF EXISTS (SELECT 1 FROM ('+(incluirComposicaoH1?preflight.replace(/\r\n/g,'\n'):preflight).trim().replace(/;$/,'')+") AS contratos WHERE resultado <> 'OK') THEN RAISE EXCEPTION 'Contratos operacionais incompatíveis'; END IF; END $check$;\nCOMMIT;\n"
 const manifesto={status:'BLOQUEADO',referenciaHomologada:incluirComposicaoH1?'efc7a26e8a00aea1c788695bf69b758cb3ad0f54':'07baad96d527e8975782fcb52a3d6c51595a07b7',
  politicaTentativas:incluirComposicaoH1?'CANDIDATA_COMPOSTA_H1':incluirPoliticaTentativas?'CANDIDATA_NAO_LIBERADA':'NAO_INCLUIDA',
  migrations:entradas.map(({path,sha256,fontes})=>({path,sha256,...(fontes?{fontes}:{})})),sha256:hash(sql)}
 if(incluirM08){
  manifesto.perfil='POS_H1_M08'; manifesto.modoInicial='legado'
  manifesto.destinoDeclarado={projectRef:'zdxrznerbxxdxdhlhmle',banco:'postgres',login:'postgres',postgresMajor:17,tls:'verify-full'}
  manifesto.condicoes=['Preflight autenticado com referencia revisada','Confirmacao dos consumidores e da transicao legada','Backup com restauracao verificada','Revisao da variante restrita ao destino','Autorizacao explicita para implantar']
  manifesto.acoes=[]
  for(const [acao,path] of [['reversao_operacional',reversaoM08],['preflight_fila','database/admin/etapa15/preflight-notificacoes-m08.sql']]){
   const raw=readFileSync(new URL(path,root),'utf8').replace(/\r\n/g,'\n')
   manifesto.acoes.push({acao,path,sha256:hash(raw)})
  }
 }
 if(incluirComposicaoH1)manifesto.normalizacaoEntradas='UTF-8/LF'
 return {sql,manifesto}
}
if(process.argv[1]&&import.meta.url===pathToFileURL(resolve(process.argv[1])).href){
 const out=process.argv[2];assert.ok(out,'Informe diretorio de revisao')
 const opcao=process.argv[3]
 assert.ok(opcao===undefined||opcao==='--composicao-h1'||opcao==='--pos-h1-m08','Opção desconhecida')
 const {sql,manifesto}=gerarPacote({incluirComposicaoH1:opcao!==undefined,incluirM08:opcao==='--pos-h1-m08'})
 mkdirSync(out,{recursive:true})
 writeFileSync(resolve(out,'operacional.sql'),sql,{flag:'wx'})
 writeFileSync(resolve(out,'manifesto.json'),JSON.stringify(manifesto,null,2)+'\n',{flag:'wx'})
}
