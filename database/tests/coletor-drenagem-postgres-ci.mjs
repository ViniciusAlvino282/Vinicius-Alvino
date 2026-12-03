import test from 'node:test'
import assert from 'node:assert/strict'
import { coletarDrenagem } from '../database/admin/etapa15/coletar-drenagem-suplementar.mjs'
// Only the disposable CI service. No URL or credentials from project secrets.
test('PostgreSQL 17: contagens reais e bloqueio preservativo',async()=>{
 assert.equal(process.env.MAGIKA_CI_DRENAGEM,'SIM')
 assert.equal(process.env.GITHUB_ACTIONS,'true')
 const {Client}= (await import(process.env.MAGIKA_PG_MODULE)).default
 const client=new Client({host:'127.0.0.1',port:55437,database:'magika_drenagem_ci',user:'postgres',password:'fixture-ci-only'})
 await client.connect()
 try{
  const {rows:[r]}=await client.query("SELECT current_database() banco,current_setting('server_version_num')::int versao,inet_server_addr()::text endereco")
  assert.equal(r.banco,'magika_drenagem_ci')
  assert.ok(r.versao>=170000&&r.versao<180000)
  await client.query(`CREATE SCHEMA cron;
 CREATE TABLE cron.job(active boolean,command text);
 CREATE TABLE public.operacoes_criacao_grupo_whatsapp(status text,lease_token uuid,lease_expires_at timestamptz,chamada_externa_iniciada_em timestamptz);
 CREATE TABLE public.operacoes_grupo_whatsapp(LIKE public.operacoes_criacao_grupo_whatsapp,acao text);
 CREATE TABLE public.notificacoes(status text,lease_token uuid,lease_expires_at timestamptz,envio_iniciado_em timestamptz);
 INSERT INTO cron.job VALUES(true,'select gerar_notificacoes_automaticas()');
 INSERT INTO public.operacoes_criacao_grupo_whatsapp VALUES
 ('processando',gen_random_uuid(),now()+interval '1 hour',now()),
 ('concluida',null,null,now());
 INSERT INTO public.operacoes_grupo_whatsapp VALUES
 ('indeterminada',null,null,now(),'adicionar'),
 ('pendente',gen_random_uuid(),now()-interval '1 hour',null,'adicionar'),
 ('falha',null,null,null,'remover'),
 ('pendente',gen_random_uuid(),null,null,'remover'),
 ('pendente',null,null,null,'desconhecida');
 INSERT INTO public.notificacoes VALUES('pendente',null,null,null),('enviada',null,null,now());`)
  const a=await coletarDrenagem(client),f=a.evidencia.filas
  assert.equal(a.resultado,'BLOQUEADO');assert.equal(a.autorizado,false)
  assert.equal(a.cronAtivo,1);assert.equal(a.acoesDesconhecidas,1)
  assert.equal(f.criacao.leasesVigentes,1);assert.equal(f.criacao.emTransito,1)
  assert.equal(f.inclusao.indeterminadas,1);assert.equal(f.inclusao.leasesExpirados,1)
  assert.equal(f.remocao.falhasSemTriagem,1);assert.equal(f.remocao.leasesExpirados,1)
  assert.equal(f.notificacao.pendentesSemTriagem,1);assert.equal(f.notificacao.emTransito,0)
  assert.equal((await client.query('SELECT count(*)::int AS n FROM public.operacoes_grupo_whatsapp')).rows[0].n,5)
  // A second independent empty snapshot still cannot certify external suspension.
  await client.query('TRUNCATE public.operacoes_criacao_grupo_whatsapp,public.operacoes_grupo_whatsapp,public.notificacoes; UPDATE cron.job SET active=false')
  const b=await coletarDrenagem(client)
  assert.equal(b.cronAtivo,0);assert.equal(b.acoesDesconhecidas,0)
  for(const fila of Object.values(b.evidencia.filas))assert.ok(Object.values(fila).every(v=>v===0))
  assert.equal(b.resultado,'BLOQUEADO');assert.equal(b.autorizado,false)
 }finally{await client.end()}
})
