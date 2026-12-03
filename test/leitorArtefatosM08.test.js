import test from 'node:test'
import assert from 'node:assert/strict'
import {mkdtemp,writeFile,symlink,link,rm} from 'node:fs/promises'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {createHash} from 'node:crypto'
import {lerArtefatos} from '../database/admin/etapa15/ler-artefatos-suplementares.mjs'
const b=Buffer.from('fixture'),h=createHash('sha256').update(b).digest('hex')
async function fixture(fn){const dir=await mkdtemp(join(tmpdir(),'magika-art-'));try{await fn(dir)}finally{await rm(dir,{recursive:true,force:true})}}
test('leitor verifica bytes reais',()=>fixture(async d=>{await writeFile(join(d,h),b,{mode:0o600});assert.deepEqual((await lerArtefatos(d,[h,h])).get(h),b)}))
test('rejeita hash adulterado',()=>fixture(async d=>{await writeFile(join(d,h),'outro');await assert.rejects(lerArtefatos(d,[h]))}))
test('rejeita traversal',()=>fixture(async d=>assert.rejects(lerArtefatos(d,['../x']))))
test('rejeita link simbolico',()=>fixture(async d=>{await writeFile(join(d,'origem'),b);await symlink(join(d,'origem'),join(d,h));await assert.rejects(lerArtefatos(d,[h]))}))
test('rejeita hardlink',()=>fixture(async d=>{await writeFile(join(d,'origem'),b);await link(join(d,'origem'),join(d,h));await assert.rejects(lerArtefatos(d,[h]))}))
test('rejeita limite total',()=>fixture(async d=>{await writeFile(join(d,h),b);await assert.rejects(lerArtefatos(d,[h],{limiteTotal:1}))}))
test('rejeita arquivo ausente',()=>fixture(async d=>assert.rejects(lerArtefatos(d,[h]))))
