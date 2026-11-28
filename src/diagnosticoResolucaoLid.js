import { createWhatsApp } from './whatsapp.js';

const TELEFONE = (process.env.WA_DIAGNOSTICO_TELEFONE || '').trim();
const GRUPO = (process.env.WA_DIAGNOSTICO_GRUPO_ID || '').trim();

if (!/^\d{10,15}$/.test(TELEFONE)) {
  throw new Error('Defina WA_DIAGNOSTICO_TELEFONE com um telefone válido.')
}

if (!/^\d+@g\.us$/.test(GRUPO)) {
  throw new Error('Defina WA_DIAGNOSTICO_GRUPO_ID com o JID do grupo.')
}

function mascarar(valor) {
  if (!valor) return null;
  const [identificador, dominio] = valor.split('@');
  return `${identificador.slice(0, 6)}...${dominio ? '@' + dominio : ''}`;
}

async function main() {
  const wa = createWhatsApp();

  try {
    await wa.start();
    await wa.waitOpen(120000);

    const sock = wa.socket();

    console.log('\nConsultando grupo...');
    const metadata = await sock.groupMetadata(GRUPO);

    console.log('Addressing mode:', metadata.addressingMode);
    console.log('Participantes:', metadata.participants.length);

    console.log('\nConsultando telefone...');
    const contatos = await sock.onWhatsApp(TELEFONE);

    if (!Array.isArray(contatos)) {
      throw new Error('onWhatsApp não retornou uma lista válida.');
    }

    const encontrados = contatos.filter(
      contato => contato.exists === true && contato.lid
    );

    console.log('Contatos retornados:', contatos.length);
    console.log('Contatos com LID:', encontrados.length);

    if (encontrados.length !== 1) {
      throw new Error(
        'Não foi possível identificar exatamente um contato com LID.'
      );
    }

    const contato = encontrados[0];
    const lid = contato.lid.split(':')[0];

    const presente = metadata.participants.some(participante => {
      const ids = [
        participante.id,
        participante.lid
      ].filter(Boolean);

      return ids.some(id => id.split(':')[0] === lid);
    });

    console.log('\nResultado do diagnóstico:');
    console.log(JSON.stringify({
      addressingMode: metadata.addressingMode,
      telefoneEncontrado: contato.exists === true,
      pn: mascarar(contato.jid),
      lid: mascarar(contato.lid),
      lidJaPresenteNoGrupo: presente,
      quantidadeParticipantes: metadata.participants.length,
      identificadorResolvido:
        metadata.addressingMode === 'lid'
          ? mascarar(contato.lid)
          : metadata.addressingMode === 'pn'
            ? mascarar(contato.jid)
            : null
    }, null, 2));

  } finally {
    await wa.stop();
  }
}

main().catch(error => {
  console.error('\nFalha no diagnóstico:', error.message);
  process.exitCode = 1;
});
