import { avaliarDrenagem } from './avaliar-drenagem-suplementar.mjs'
import assert from 'node:assert/strict'

// A conservative collector for the observed legacy schema. Caller must supply
// a dedicated trusted pg Client, already connected to the authorized destination.
// No data mutations, no row identifiers, no messages or credentials returned.
const fontes = [
 ['criacao','public.operacoes_criacao_grupo_whatsapp', "TRUE", "chamada_externa_iniciada_em"],
 ['inclusao','public.operacoes_grupo_whatsapp', "acao = 'adicionar'", "chamada_externa_iniciada_em"],
 ['remocao','public.operacoes_grupo_whatsapp', "acao = 'remover'", "chamada_externa_iniciada_em"],
 ['notificacao','public.notificacoes', "TRUE", "envio_iniciado_em"]
]
const terminais = "'concluida','enviada','cancelada'"
const sql = fontes.map(([fila,tabela,filtro,marcador])=>`SELECT '${fila}' AS fila,
 count(*) FILTER (WHERE lease_token IS NOT NULL AND lease_expires_at > now())::int AS "leasesVigentes",
 count(*) FILTER (WHERE lease_token IS NOT NULL AND (lease_expires_at <= now() OR lease_expires_at IS NULL))::int AS "leasesExpirados",
 count(*) FILTER (WHERE status IS NULL OR status NOT IN (${terminais},'pendente','falha','indeterminada') OR
 (status NOT IN (${terminais}) AND ${marcador} IS NOT NULL))::int AS "emTransito",
 count(*) FILTER (WHERE status = 'indeterminada')::int AS indeterminadas,
 count(*) FILTER (WHERE status = 'pendente')::int AS "pendentesSemTriagem",
 count(*) FILTER (WHERE status = 'falha')::int AS "falhasSemTriagem"
 FROM ${tabela} WHERE ${filtro}`).join(' UNION ALL ')
export async function coletarDrenagem(client) {
 await client.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY')
 try {
  const {rows:[identidade]}=await client.query("SELECT current_setting('transaction_read_only') AS leitura,current_setting('transaction_isolation') AS isolamento, now()::text AS instante")
  assert.equal(identidade?.leitura,'on')
  assert.equal(identidade?.isolamento,'repeatable read')
  const {rows}=await client.query(sql)
  const {rows:[cron]}=await client.query("SELECT count(*) FILTER (WHERE active)::int AS ativos FROM cron.job WHERE command ILIKE '%gerar_notificacoes_automaticas%'")
  const {rows:[extras]}=await client.query("SELECT count(*)::int AS desconhecidas FROM public.operacoes_grupo_whatsapp WHERE acao IS NULL OR acao NOT IN ('adicionar','remover')")
  assert.equal(rows.length,fontes.length)
  const filas={}
  for(const row of rows){
   const {fila,...contagens}=row
   assert.ok(fontes.some(([nome])=>nome===fila)&&!Object.hasOwn(filas,fila),'Fila inesperada ou duplicada')
   filas[fila]=contagens
  }
  // SQL cannot establish that external processes stopped or certify triage.
  // All pending/failed rows remain untriaged; unknown actions fail closed.
  const evidencia={produtoresSuspensos:false,consumidoresSuspensos:false,
    cronSuspenso:false,snapshotConsistente:true,filas}
  return {instante:identidade.instante,cronAtivo:cron?.ativos??null,
    acoesDesconhecidas:extras?.desconhecidas??null,evidencia,
    ...avaliarDrenagem(evidencia)}
 } finally { await client.query('ROLLBACK') }
}
