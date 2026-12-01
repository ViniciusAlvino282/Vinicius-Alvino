import { execFileSync, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../../..', import.meta.url));
const extracts = resolve(process.argv[2]);
const report = resolve(process.argv[3]);
const container = 'magika-etapa15-pg';
const docker = (...args) => execFileSync('docker', args, { encoding: 'utf8' }).trim();
const [config] = JSON.parse(docker('inspect', container));
if (config.HostConfig.NetworkMode !== 'none' || !config.HostConfig.AutoRemove ||
    !Object.hasOwn(config.HostConfig.Tmpfs ?? {}, '/var/lib/postgresql/data') ||
    config.Mounts.some(mount => mount.Type !== 'tmpfs')) {
  throw new Error('Use o container temporário da Etapa 15, sem rede ou volumes persistentes.');
}
const read = path => readFileSync(resolve(root, path), 'utf8');
const baseline = JSON.parse(read('database/admin/etapa15/comparacao.json'));
const psql = (db, sql) => spawnSync('docker', [
  'exec', '-i', container, 'psql', '-X', '-q', '-U', 'postgres', '-d', db,
  '-At', '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose', '-f', '-',
], { input: sql, encoding: 'utf8' });
const remote = baseline.remote.map(row => {
  const commands = JSON.parse(readFileSync(resolve(extracts, row.version + '.json'), 'utf8'));
  const hash = createHash('sha256').update(commands.join('\n')).digest('hex');
  if (hash !== row.sha256) throw new Error('Checksum inválido: ' + row.version);
  return [row.version, commands.map(command => command.trimEnd().endsWith(';') ? command : command + '\n;').join('\n')];
});
const local = baseline.local.map(row => [row.version, read(row.path)]);
const auth = read('database/tests/bootstrap_auth_integracao_local.sql');
const roles = `DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;`;
const checked = (db, sql) => {
  const run = psql(db, sql);
  if (run.status !== 0) throw new Error(run.error?.message ?? run.stderr);
  return run.stdout.trim();
};
checked('postgres', roles);
const result = {};
for (const [label, sequence] of [['historico_remoto', remote], ['arvore_local', local]]) {
  const db = label + '_' + process.pid;
  docker('exec', container, 'createdb', '-U', 'postgres', db);
  const provision = psql(db, auth + '\nCREATE SCHEMA extensions; SET search_path TO public, extensions;');
  if (provision.status !== 0) throw new Error(provision.stderr);
  const applied = [];
  result[label] = { applied };
  for (const [version, sql] of sequence) {
    const run = psql(db, 'SET search_path TO public, extensions;\n' + sql);
    if (run.status !== 0) {
      result[label].failure = { version, error: run.stderr.split(/\r?\n/).find(line => line.includes('ERROR:')) ?? run.error?.message ?? run.stderr.trim() };
      break;
    }
    applied.push(version);
  }
}
const fixture = name => read('database/tests/' + name + '.sql');
const migrations = new Map(local);
const history = new Map(remote);
for (const [label, groupSql, concessionSql] of [
  ['variantes_locais', migrations.get('20261117220000'), migrations.get('20261117235959')],
  ['variantes_remotas', history.get('20261119224344'), history.get('20261119224350')],
]) {
  const db = label + '_' + process.pid;
  docker('exec', container, 'createdb', '-U', 'postgres', db);
  for (const name of ['schema_base_supabase', 'patch_indices_17211011', 'seed_legacy_grupo']) {
    checked(db, fixture(name));
  }
  checked(db, `
    INSERT INTO public.turmas_grupos_whatsapp (turma_id, grupo_whatsapp_id, ativo)
    VALUES ('a1000000-0000-4000-8000-000000000002', 'a1000000-0000-4000-8000-000000000003', false);
  `);
  checked(db, groupSql);
  const backfill = checked(db, `
    SELECT ativo FROM public.turmas_grupos_whatsapp
    WHERE turma_id = 'a1000000-0000-4000-8000-000000000002'
      AND grupo_whatsapp_id = 'a1000000-0000-4000-8000-000000000003';
  `);
  checked(db, concessionSql);
  const renewal = psql(db, read('database/admin/etapa15/renovacao-vinculo.sql'));
  result[label] = {
    backfillActive: backfill === 't',
    renewal: {
      exit: renewal.status,
      paymentCreated: renewal.stdout.trim() === 't',
      error: renewal.stderr.split(/\r?\n/).find(line => line.includes('ERROR:')) ?? null,
    },
  };
}
writeFileSync(report, JSON.stringify(result, null, 2) + '\n');
console.log(JSON.stringify(result, null, 2));
