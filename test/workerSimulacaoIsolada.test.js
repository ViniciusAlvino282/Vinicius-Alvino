
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import test from 'node:test'
import { fileURLToPath } from 'node:url'
import { stripVTControlCharacters } from 'node:util'

const hook = 'data:text/javascript,' + encodeURIComponent(
  'import {registerHooks} from "node:module"; registerHooks({resolve(id, ctx, next) {' +
  ' if (id === "@supabase/supabase-js" || id === "./whatsapp.js") throw new Error("TRANSPORTE_REAL_IMPORTADO");' +
  ' return next(id,ctx); }});'
)

for (const [arquivo, modo, acao] of [
  ['workerInclusaoGrupos.js', 'WORKER_INCLUSAO_MODE', 'adicionar'],
  ['workerGrupos.js', 'WORKER_GRUPOS_MODE', 'remover']
]) {
  test(arquivo + ' simula offline com configuracao operacional presente', () => {
    const caminho = fileURLToPath(new URL('../src/' + arquivo, import.meta.url))
    for (const config of [{SUPABASE_URL:'',SUPABASE_SECRET_KEY:''},
      {SUPABASE_URL:'https://fixture.invalid',SUPABASE_SECRET_KEY:'segredo-ficticio',WA_AUTH_DIR:'/fixture/sessao'}]) {
      const r = spawnSync(process.execPath, ['--import',hook,caminho], {
        encoding:'utf8', timeout:5000,
        env:{...process.env,...config,[modo]:'SIMULACAO',WORKER_INCLUSAO_LIMIT:'1',WORKER_GRUPOS_LIMIT:'1',
          WORKER_INCLUSAO_OPERACAO_ID:'',WORKER_GRUPOS_OPERACAO_ID:'',WORKER_GRUPOS_CONFIRMA_REMOCAO:'SIM',
          WORKER_INCLUSAO_CONFIRMA_ADICAO:'SIM',WORKER_CONFIRMA_PRODUCAO:'SIM'}
      })
      assert.equal(r.status,0,r.stderr)
      const saida = stripVTControlCharacters(r.stdout)
      assert.match(saida,/Fixture local processada/)
      assert.match(saida,new RegExp(acao))
      assert.match(saida,acao==='adicionar'?/presenteDepois: true/:/presenteDepois: false/)
      assert.doesNotMatch(stripVTControlCharacters(r.stderr)+saida,/TRANSPORTE_REAL_IMPORTADO|segredo-ficticio/)
    }
  })
}
