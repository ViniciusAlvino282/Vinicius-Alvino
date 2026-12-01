import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';

const root = new URL('../../../', import.meta.url);
const matrix = JSON.parse(readFileSync(new URL('comparacao.json', import.meta.url), 'utf8'));
const digest = text => createHash('sha256').update(text).digest('hex');
const stable = text => text.replace(/^\\(?:un)?restrict\b.*$/gm, '');

export async function avaliarMigrations({ Client, connectionString, database, nome, docker, container, output }) {
  const adminUrl = new URL(connectionString);
  adminUrl.pathname = '/postgres';
  const admin = new Client({ connectionString: adminUrl.href });
  const dump = (db, mode) => stable(docker([
    'exec', container, 'pg_dump', '-U', 'postgres', '--' + mode, db,
  ]));
  const snapshot = db => ({
    schema: dump(db, 'schema-only'),
    data: dump(db, 'data-only'),
  });
  const baseline = snapshot(database);
  const results = [];
  const candidate = [];
  const withClone = async (suffix, run) => {
    const clone = database + '_' + suffix;
    await admin.query('CREATE DATABASE ' + nome(clone) + ' TEMPLATE ' + nome(database));
    try {
      return await run(clone);
    } finally {
      await admin.query('DROP DATABASE ' + nome(clone));
    }
  };
  const execute = (db, path) => {
    const sql = readFileSync(new URL(path, root), 'utf8');
    try {
      docker(['exec', '-i', container, 'psql', '-Xq', '-U', 'postgres', '-d', db,
        '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose', '-f', '-'], sql);
      return { path, status: 'ok' };
    } catch (error) {
      const message = error.message.split(/\r?\n/).find(line => line.includes('ERROR:'));
      if (!message) throw error;
      return { path, status: 'erro', error: message };
    }
  };
  const tests = ['criacao_grupo_whatsapp', 'concessoes_grupos_whatsapp', 'fixtures_concorrencia_local',
    'reentrada_token_criacao_grupo_local', 'criacao_multipla_local'];
  const creation = ['20261120120000', '20261120121000', '20261126121000'];
  const renewal = ['20261126120000', '20261126122000', '20261126123000'];
  const combined = [...creation, ...renewal];
  const evaluate = (label, versions) => withClone(label, async clone => {
    const sequence = matrix.local.filter(({ version }) => versions.includes(version));
    const applied = [];
    for (const migration of sequence) {
      const execution = execute(clone, migration.path);
      applied.push(execution);
      if (execution.status === 'erro') break;
    }
    const regression = applied.some(run => run.status === 'erro') ? [] : tests.map(
      test => execute(clone, 'database/tests/' + test + '.sql'),
    );
    const result = { label, applied, regression };
    candidate.push(result);
    return result;
  });
  const approved = result => result.regression.length === tests.length &&
    result.regression.every(test => test.status === 'ok');
  let selected = combined;
  await admin.connect();
  try {
    for (const migration of matrix.local) {
      await withClone('probe', async clone => {
        const execution = execute(clone, migration.path);
        if (execution.status === 'erro') {
          results.push(execution);
          return;
        }
        const after = snapshot(clone);
        const beforeLines = new Set(baseline.schema.split('\n'));
        const afterLines = new Set(after.schema.split('\n'));
        const removed = [...beforeLines].filter(line => !afterLines.has(line));
        const added = [...afterLines].filter(line => !beforeLines.has(line));
        results.push({
          path: migration.path,
          status: after.schema === baseline.schema && after.data === baseline.data ? 'sem_alteracao' : 'altera_base',
          schema: digest(after.schema),
          data: digest(after.data),
          removedLines: removed.length,
          addedLines: added.length,
          changedDeclarations: [...removed, ...added].filter(line => /^(?:CREATE|ALTER|GRANT|REVOKE)\b/.test(line)),
        });
      });
    }
    for (const [label, versions] of [
      ['catalogo', []],
      ['criacao_inicial', creation.slice(0, 2)],
      ['criacao', creation],
      ['criacao_e_renovacao', combined],
    ]) {
      await evaluate(label, versions);
    }
    if (approved(candidate.at(-1))) {
      for (const version of combined) {
        const remaining = selected.filter(item => item !== version);
        if (approved(await evaluate('sem_' + version, remaining))) selected = remaining;
      }
      if (!approved(await evaluate('selecionada', selected))) selected = [];
    } else {
      selected = [];
    }
  } finally {
    await admin.end();
  }
  const selectedPaths = matrix.local.filter(({ version }) => selected.includes(version)).map(({ path }) => path);
  const evidence = { base: matrix.commit, schema: digest(baseline.schema), data: digest(baseline.data),
    migrations: results, candidate, selected: selectedPaths };
  writeFileSync(output, JSON.stringify(evidence, null, 2) + '\n');
  console.log('Migrations avaliadas isoladamente:', results.length);
  return selectedPaths;
}
