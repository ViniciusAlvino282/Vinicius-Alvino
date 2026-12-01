import { createHash } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const output = fileURLToPath(new URL('.', import.meta.url));
const repository = resolve(output, '../../..');
const extracts = resolve(process.argv[2] ?? '../etapa15-privado');
const git = (...args) => execFileSync('git', args, { cwd: repository });
const base = git('rev-parse', '7f818849').toString().trim();
const json = path => JSON.parse(readFileSync(path, 'utf8'));
const hash = (algorithm, bytes) => createHash(algorithm).update(bytes).digest('hex');
const save = (name, value) => writeFileSync(join(output, name), JSON.stringify(value, null, 2) + '\n');
const normalize = sql => sql.replace(/^\uFEFF/, '').replace(/\r\n/g, '\n').trim();
const tree = git('ls-tree', '-rz', '--full-tree', base).toString('utf8').split('\0').filter(Boolean)
  .map(entry => {
    const tab = entry.indexOf('\t');
    const [mode, type, oid] = entry.slice(0, tab).split(' ');
    return { path: entry.slice(tab + 1), mode, type, oid };
  });
const remote = json(join(output, 'inventario-remoto.json')).map(row => {
  const statements = json(join(extracts, row.version + '.json'));
  const sql = statements.join('\n');
  if (hash('md5', sql) !== row.checksum || Buffer.byteLength(sql) !== row.bytes) {
    throw new Error('Falha no checksum ou tamanho da versão ' + row.version);
  }
  return { ...row, statements: statements.length, sha256: hash('sha256', sql), sql };
});
const local = tree.filter(row => /(?:^|\/)migrations\/[^/]+\.sql$/i.test(row.path)).map(row => {
  const [, version, name] = /\/(\d+)_([^/]+)\.sql$/.exec(row.path);
  const sql = git('cat-file', 'blob', row.oid).toString('utf8');
  return { path: row.path, version, name, sha256: hash('sha256', sql), sql };
});
const pairs = local.flatMap(l => remote.flatMap(r => {
  const sameVersion = l.version === r.version;
  const sameName = l.name === r.name;
  let text = 'divergente';
  if (l.sql === r.sql) text = 'exato';
  else if (normalize(l.sql) === normalize(r.sql)) text = 'normalizado';
  else if (normalize(l.sql).replace(/;$/, '') === normalize(r.sql).replace(/;$/, '')) text = 'terminador';
  if (!sameVersion && !sameName && text === 'divergente') return [];
  return [{ local: l.path, remote: r.version, sameVersion, sameName, text }];
}));
save('arvore-github.json', { commit: base, paths: tree });
save('comparacao.json', {
  commit: base,
  remote: remote.map(({ sql, ...row }) => row),
  local: local.map(({ sql, ...row }) => row),
  pairs,
  remoteUnmatched: remote.filter(r => !pairs.some(p => p.remote === r.version)).map(r => r.version),
  localUnmatched: local.filter(l => !pairs.some(p => p.local === l.path)).map(l => l.path),
});
console.log(JSON.stringify({ tree: tree.length, remote: remote.length, local: local.length, pairs }, null, 2));
