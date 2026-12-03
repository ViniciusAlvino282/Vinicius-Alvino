import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {pathToFileURL} from 'node:url'

export function gerarReversaoProtecaoNotificacoes(){
 const fontes=[
  ['../../migrations/20261127061312_integra_compensacao_e_notificacoes.sql','integracao_privada.reivindicar_notificacoes'],
  ['./candidata-identidade-escopo-composto.sql','public.iniciar_envio_notificacao']
 ]
 const ddl=fontes.map(([arquivo,nome])=>{
  const texto=readFileSync(new URL(arquivo,import.meta.url),'utf8').replace(/\r\n/g,'\n')
  const inicio=texto.indexOf('CREATE OR REPLACE FUNCTION '+nome+'(')
  assert.ok(inicio>=0)
  const trecho=texto.slice(inicio).match(/^CREATE OR REPLACE FUNCTION [\s\S]*?\$function\$;/)
  assert.ok(trecho && trecho[0].includes('AS $function$'))
  return trecho[0]
 })
 return [
  'BEGIN;',
  "DO $$ BEGIN IF current_database() !~ '^magika_adaptador_[a-f0-9]{8}$' OR session_user <> 'postgres'",
  "OR current_user <> 'postgres' OR EXISTS (SELECT 1 FROM pg_constraint WHERE conname='integracao_bloqueada')",
  "THEN RAISE EXCEPTION 'Reversao somente em clone descartavel'; END IF; END $$;",
  ...ddl,
  'DROP FUNCTION magika_private.cancelar_notificacao_obsoleta(public.notificacoes,text,text);',
  'DROP FUNCTION magika_private.motivo_obsolescencia_notificacao(public.notificacoes);',
  'COMMIT;',''
 ].join('\n')
}

if(process.argv[1]&&import.meta.url===pathToFileURL(resolve(process.argv[1])).href){
 assert.equal(process.argv.length,2)
 process.stdout.write(gerarReversaoProtecaoNotificacoes())
}
