import {open,lstat,realpath} from 'node:fs/promises'
import {constants} from 'node:fs'
import {join,resolve} from 'node:path'
import {createHash} from 'node:crypto'
const hex=v=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v)
// Linux trusted custody directory, not writable by untrusted users.
// No paths supplied by evidence; names are exactly the expected SHA-256.
export async function lerArtefatos(root,hashes,{limiteTotal=64*1024*1024}={}){
 if(process.platform!=='linux'||!Number.isInteger(constants.O_NOFOLLOW))throw Error('Plataforma de custodia nao homologada')
 if(!Array.isArray(hashes)||hashes.length>256||!hashes.every(hex)||!Number.isSafeInteger(limiteTotal)||limiteTotal<1||limiteTotal>64*1024*1024)throw Error('Limites invalidos')
 const dir=resolve(root),st=await lstat(dir)
 if(!st.isDirectory()||st.isSymbolicLink()||await realpath(dir)!==dir||(st.mode&0o022)!==0)throw Error('Diretorio nao confiavel')
 const mapa=new Map();let total=0
 for(const h of new Set(hashes)){
  const f=await open(join(dir,h),constants.O_RDONLY|constants.O_NOFOLLOW|constants.O_NONBLOCK)
  try{
   const a=await f.stat()
   if(!a.isFile()||a.nlink!==1||(a.mode&0o022)!==0||a.size<1||a.size>16*1024*1024||total+a.size>limiteTotal)throw Error('Artefato invalido')
   const b=Buffer.alloc(a.size);let off=0
   while(off<b.length){const {bytesRead}=await f.read(b,off,b.length-off,off);if(!bytesRead)throw Error('Leitura incompleta');off+=bytesRead}
   const extra=await f.read(Buffer.alloc(1),0,1,off),z=await f.stat()
   if(extra.bytesRead||a.size!==z.size||a.mtimeMs!==z.mtimeMs||a.ctimeMs!==z.ctimeMs||createHash('sha256').update(b).digest('hex')!==h)throw Error('Integridade divergente')
   total+=b.length;mapa.set(h,b)
  }finally{await f.close()}
 }
 return mapa
}
