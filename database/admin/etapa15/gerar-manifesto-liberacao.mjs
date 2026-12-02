import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { readFileSync, writeFileSync } from 'node:fs'
import { gerarPacote } from './gerar-pacote-operacional.mjs'

const [saida, preparacao] = process.argv.slice(2)
assert.ok(saida && /^[0-9a-f]{40}$/.test(preparacao ?? ''),'Informe o arquivo e o commit completo da preparação')
const git = (...args) => execFileSync('git',args,{encoding:'utf8'}).trim()
const { manifesto } = gerarPacote({incluirComposicaoH1:true})
assert.equal(manifesto.migrations.length,43)
assert.equal(manifesto.sha256,'dbb034e4ddaf55a98da92b0d5e32328e384adcb28cdd4699586d4c594b428626')
assert.equal(git('rev-parse','HEAD'),preparacao,'Gere a partir do checkout da preparação')
git('merge-base','--is-ancestor',manifesto.referenciaHomologada,preparacao)
assert.equal(git('status','--porcelain'),'','Checkout da preparação deve estar limpo')
const dependencias = JSON.parse(readFileSync(new URL('../../../package.json',import.meta.url),'utf8')).dependencies
const liberacao = {
  ...manifesto, preparacao, appsmith:'84fdc380b21f75484dffc2f2474f43654ccaddd3',
  dependencias, runtimeLaboratorio:{postgres:'17', appsmith:'2.7.2', goTrue:'2.198.0', postgrest:'14.18', nodeCI:'22'},
  ciH1:{postgresql:46974747112, assinaturas:46974747128, windows:46974747304, criacao:46974747207},
  aceite:['preflight remoto autorizado e compatível','consumidores confirmados e suspensos','backup recuperável',
    'variante de produção homologada separadamente','autorização explícita para a janela'],
  autorizado:false
}
writeFileSync(saida,JSON.stringify(liberacao,null,2)+'\n',{flag:'wx'})
