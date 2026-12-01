import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';

const root = new URL('../../../', import.meta.url);
const evidence = JSON.parse(readFileSync(new URL('avaliacao-catalogo.json', import.meta.url), 'utf8'));
const hash = sql => createHash('sha256').update(sql).digest('hex');
const existing = [
  'reservar_criacao_grupo_whatsapp(uuid,uuid,integer)',
  'ativar_matricula_apos_pagamento()',
  'reivindicar_inclusao_especifica_grupo_whatsapp(uuid,uuid,integer)',
  'confirmar_inclusao_grupo_whatsapp(uuid,uuid,uuid,text,jsonb)',
  'marcar_inicio_criacao_grupo_whatsapp(uuid,uuid,uuid)',
];

export function ensaiarReversao({ docker, container, database, output }) {
  const db = database + '_reversao';
  const restored = database + '_restaurado';
  const run = (target, sql) => docker(['exec', '-i', container, 'psql', '-U', 'postgres', '-XAtq',
    '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose', '-d', target, '-f', '-'], sql);
  const dump = (target, mode) => hash(docker(['exec', container, 'pg_dump', '-U', 'postgres', '--' + mode, target])
    .replace(/^\\(?:un)?restrict\b.*$/gm, ''));
  const snapshot = target => ({ schema: dump(target, 'schema-only'), data: dump(target, 'data-only') });
  const read = path => readFileSync(new URL(path, root), 'utf8');
  const paths = evidence.selected;
  assert.deepEqual(paths.map(path => path.split('/').at(-1).slice(0, 14)),
    ['20261120120000', '20261120121000', '20261126120000', '20261126121000']);

  docker(['exec', container, 'createdb', '-U', 'postgres', '-T', database, db]);
  run(db, "INSERT INTO public.alunos(id,nome) VALUES ('a1500000-0000-4000-8000-000000000001','Controle sintético de reversão');");
  const before = snapshot(db);
  const previous = existing.map(signature => run(db, `SELECT pg_get_functiondef('public.${signature}'::regprocedure);`) + ';');
  docker(['exec', container, 'pg_dump', '-U', 'postgres', '-Fc', '-f', '/tmp/etapa15.dump', db]);

  run(db, read(paths[0]));
  const checkpoint = snapshot(db);
  assert.notEqual(checkpoint.schema, before.schema);
  const second = read(paths[1]);
  assert.match(second, /commit;\s*$/i);
  assert.throws(() => run(db, second.replace(/commit;\s*$/i, 'SELECT 1/0;\nCOMMIT;')), /22012/);
  assert.deepEqual(snapshot(db), checkpoint);
  for (const path of paths.slice(1)) run(db, read(path));
  const deployed = snapshot(db);
  assert.notEqual(deployed.schema, checkpoint.schema);
  assert.equal(run(db, "SELECT relrowsecurity FROM pg_class WHERE oid='public.participantes_criacao_grupo_whatsapp'::regclass;"), 't');
  const tests = ['criacao_grupo_whatsapp', 'concessoes_grupos_whatsapp', 'fixtures_concorrencia_local',
    'reentrada_token_criacao_grupo_local', 'criacao_multipla_local'];
  // A fixture de concorrência faz commit. Execute-a em outra cópia da sequência aplicada.
  const verification = database + '_verificacao';
  docker(['exec', container, 'createdb', '-U', 'postgres', '-T', db, verification]);
  for (const test of tests) run(verification, read('database/tests/' + test + '.sql'));

  const compensate = `BEGIN;
    LOCK TABLE public.participantes_criacao_grupo_whatsapp IN ACCESS EXCLUSIVE MODE;
    DO $$BEGIN
      IF EXISTS (SELECT FROM public.participantes_criacao_grupo_whatsapp) THEN
        RAISE EXCEPTION 'Reversão interrompida: há participantes gravados';
      END IF;
    END$$;
    ${previous.slice(0, 4).join('\n')}
    DROP FUNCTION public.fuso_renovacao_grupo_whatsapp(uuid,uuid);
    DROP TRIGGER proteger_criacao_grupo_multipla ON public.operacoes_criacao_grupo_whatsapp;
    DROP FUNCTION public.reconciliar_criacao_grupo_whatsapp_multipla(uuid,jsonb);
    DROP FUNCTION public.confirmar_criacao_grupo_whatsapp_multipla(uuid,uuid,uuid,jsonb);
    DROP FUNCTION public.reservar_criacao_grupo_whatsapp_multipla(uuid,uuid,integer,integer);
    DROP FUNCTION public.proteger_criacao_grupo_multipla();
    DROP FUNCTION public.elegiveis_criacao_grupo_multipla(uuid);
    DROP TABLE public.participantes_criacao_grupo_whatsapp;
    ${previous[4]}
    COMMIT;`;
  run(verification, `
    WITH reserva AS (
      SELECT operacao_id FROM public.reservar_criacao_grupo_whatsapp(
        '33333333-3333-4333-8333-333333333301', 'a1500000-0000-4000-8000-000000000002', 240
      )
    )
    INSERT INTO public.participantes_criacao_grupo_whatsapp
      (operacao_criacao_id, aluno_id, matricula_id, pagamento_id, ordem, jid_planejado)
    SELECT operacao_id, '11111111-1111-4111-8111-111111111101',
      '55555555-5555-4555-8555-555555555501', '66666666-6666-4666-8666-666666666601',
      1, '5581999990101@s.whatsapp.net'
    FROM reserva WHERE operacao_id IS NOT NULL;`);
  assert.equal(run(verification, 'SELECT count(*) FROM public.participantes_criacao_grupo_whatsapp;'), '1');
  const withWrites = snapshot(verification);
  assert.throws(() => run(verification, compensate), /P0001/);
  assert.deepEqual(snapshot(verification), withWrites);

  run(db, compensate);
  assert.deepEqual(snapshot(db), before);

  docker(['exec', container, 'createdb', '-U', 'postgres', '-T', 'template0', restored]);
  docker(['exec', container, 'pg_restore', '-U', 'postgres', '--exit-on-error', '--clean', '--if-exists',
    '-d', restored, '/tmp/etapa15.dump']);
  assert.deepEqual(snapshot(restored), before);
  writeFileSync(output, JSON.stringify({
    source: 'edd2cddb2490f284569863fd33e77b47426df506',
    server: run(db, 'SHOW server_version;'),
    paths, before, checkpoint, deployed, tests,
    interruptedStep: paths[1], interruptionSqlstate: '22012',
    resumedFrom: paths[1], compensationMatchesBackup: true, restoredBackupMatches: true,
    compensationBlockedWithNewRows: true,
  }, null, 2) + '\n');
  console.log('Interrupção, retomada, compensação e restauração verificadas.');
}
