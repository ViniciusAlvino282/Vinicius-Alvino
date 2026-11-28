# Isolamento de processos da Etapa 14

O ensaio bilateral anterior registrou 222 controles positivos, 158 acessos cruzados, 142 negativas corretas e 16 concessões de `THREAD_GET_CONTEXT` nas threads posteriores. O processo principal e a thread inicial passaram. O token ainda incluía a ACE do SID de logon compartilhado, e o primeiro descendente criado pelo Node recebeu essa ACE.

A correção cria o Node suspenso, com DACL explícita do processo e da thread inicial. O lançador compara os identificadores dos tokens primários antes de modificar a DACL padrão do token do filho. Confere a DACL gravada e só então retoma a thread. Uma falha nessa sequência encerra o processo criado e confirma a saída. O caminho exercitado usa `CreateProcessW`, `OpenProcessToken` e `SetTokenInformation` sob o token local sem elevação. O console mantém seu token original.

O lançador cria um evento anônimo herdável de prova. Um controle positivo compara o evento com sua duplicata local. Ainda com o filho suspenso, a sonda verifica se o mesmo evento aparece na tabela de handles do filho. O ambiente inicial contém apenas `SystemRoot`.

O ensaio local com Node inerte registrou 14 descritores no processo principal e 13 no filho, incluindo suas threads. Todos tinham o proprietário esperado e nenhum incluía a ACE compartilhada. Os 214 controles positivos passaram. Esses resultados não constituem evidência cruzada sob as identidades dedicadas.

## Regressão bilateral

Em cada identidade, publique e use a mesma versão dos três scripts listados no relatório. Lance com `-ComFilhoInerte` e passe o manifesto JSON a `coletar-isolamento-processos-etapa14.ps1`. Execute com o manifesto local e com o manifesto do outro console, enquanto os alvos estiverem vivos. Preserve as duas saídas JSON de cada console. O resultado é por alvo. A aprovação depende do PID, do horário de criação, do SID e de todos os resultados esperados. Se o provedor CIM não informar o SID do processo protegido ao observador cruzado, a coleta classifica o alvo como inconclusivo. Combine o PID e o horário de criação com uma atestação independente do SID antes de aprovar.

## Fronteiras restantes

Os logs originais foram recontados por PowerShell e pelo consolidador. Foram confirmados 428 controles próprios com Win32 0, 300 negativas cruzadas com Win32 5 e nenhuma concessão cruzada. A correlação por PID, criação, pai, SID e descritores próprios passou. A homologação integral de processos permanece inconclusiva porque 16 TIDs do controle próprio não possuem medição cruzada. Todos os TIDs cruzados estão presentes no controle próprio. Os logs não demonstram por que os conjuntos diferem.

Os identificadores dos processos e das threads, os nomes dos logs e seus hashes ficam no registro administrativo local.

A evidência complementar deve capturar as threads iniciais e posteriores em uma janela coordenada sob as duas identidades, registrando a enumeração antes e depois das sondagens. Preserve o ensaio original e limite a nova coleta à lacuna de cobertura de threads.

### Ensaio complementar de threads

A sonda anterior usou `Win32_Thread` com filtro de PID e repetiu a consulta por TID após cada conjunto de oito aberturas. Os logs originais registraram quatro negativas de acesso ao token e quatro ao descritor do processo, sem avisos de desaparecimento de TID. Assim, o material original não distingue uma diferença na enumeração inicial de uma mudança ocorrida entre as observações próprias e cruzadas.

`coletar-threads-etapa14.ps1` inicia o Node e um descendente inertes, com quatro workers JavaScript de vida longa em cada processo. Uma barreira TCP em loopback troca somente manifestos e estados do ensaio. As duas identidades terminam a enumeração inicial antes das sondagens, e ambas terminam as sondagens antes da enumeração final. A sondagem usa `OpenThread` separadamente para cada direito e fecha imediatamente qualquer handle. Cada coleta é gravada uma vez na pasta privada do observador.

A fonte principal de cobertura é o snapshot x64 de `SystemProcessInformation` com TID e criação da thread. A coleta também registra a projeção CIM para explicar diferenças entre os enumeradores. Em teste local sob um único token, os dois métodos listaram os mesmos 17 TIDs do pai e 16 TIDs do descendente. Um segundo teste local encontrou conjuntos estáveis e 264 controles positivos. A hipótese de diferença de visibilidade sob a outra identidade depende da execução bilateral.

O consolidador aceita os dois JSONs complementares após os quatro parâmetros originais. O relatório mantém os resultados originais e complementares em campos distintos. Uma concessão cruzada reprova. Um TID desaparecido, recriado, duplicado ou sem os oito direitos torna a cobertura inconclusiva. Diferença de projeção CIM é registrada para diagnóstico quando os quatro snapshots nativos concordam.

`atestar-isolamento-processos-etapa14.mjs` correlaciona as coletas pelo PID e horário de criação, verifica o processo pai e usa o token e os descritores lidos pelo próprio titular para resolver a lacuna do observador cruzado. Confere separadamente cada direito do processo e de cada thread. Não requer acesso cruzado aos tokens. Use os SIDs completos do registro administrativo e os logs originais da autoridade e do executor, nessa ordem. Uma amostra sintética com 300 negativas, uma concessão em thread posterior e casos de evidência incompleta exercitam a classificação.

O transporte simulado autentica chamadas de loopback com bearer de escopo e validade limitados. A configuração chega ao simulador por stdin. Antes de adaptar o runner, é necessário provar a proteção do canal de inicialização e selecionar explicitamente os handles de IPC, além de testar chamadas sem token e com token incorreto nos processos protegidos. Os testes locais do transporte verificaram autenticação, expiração, revogação e rotação.

O runner atual usa `spawn` para a autoridade e `docker exec` para as operações administrativas. A composição sob identidades dedicadas deve manter o orquestrador de banco em um processo separado dos dois workers, usar entradas protegidas por identidade para iniciar cada worker e entregar a configuração por IPC somente depois da verificação do token. O primeiro ensaio do canal deve usar um marcador aleatório descartável, confirmar a recepção pelo destinatário correto e a recusa no outro SID, incluindo a recusa explícita de uma conexão local sem bearer.

Para o bloqueio PostgreSQL, a primeira etapa é identificar o SQLSTATE sob cada identidade protegida e correlacioná-lo com as regras HBA efetivas e com o papel consultado. Qualquer mudança proposta deve ser demonstrada primeiro em um banco de ensaio no contêiner existente, com papéis dedicados e teste explícito de recusa nos bancos históricos. O HBA e o banco histórico permanecem intocados.

A aprovação também depende de arquivos, Docker, WSL e composição simulada sob os workers protegidos. O modo INTEGRACAO continua bloqueado.

## Retomada em outro computador

1. Após a publicação, clone o repositório ou acesse o clone existente e selecione a branch **codex/continuidade-etapa14**.
2. Instale Node.js 26 e npm. Na raiz, execute **npm ci** para instalar as dependências do lockfile e **npm test** para executar os testes unitários. A validação do checkpoint usou Node.js 26.13.1. Os testes unitários dispensam o arquivo de ambiente e usam clientes simulados.
3. Se precisar de configuração local, copie **.env.example** para **.env**. Preserve **SIMULACAO** e as confirmações desabilitadas durante a retomada. Configure localmente os caminhos, a sessão dedicada e os segredos necessários a cada ensaio. O journal requer uma pasta absoluta separada da sessão e uma chave HMAC independente que fica fora do Git.
4. Para um ensaio administrativo autorizado do controle RPC, informe **SUPABASE_URL** para a conexão e configure **INTEGRACAO_ORIGEM_AUTORIZADA** separadamente com a origem HTTP canônica em loopback. Inclua a porta quando ela não for a padrão e deixe a origem sem barra final. A URL de conexão deve coincidir com essa origem e pode terminar em uma única barra. O controle exige confirmação explícita, uma chave publicável e credenciais dedicadas. O modo **INTEGRACAO** do worker continua bloqueado até a homologação integral.

A etapa administrativa requer Windows x64, Windows PowerShell 5.1, NTFS e CIM. O lançador atual espera Node.js em **C:\Program Files\nodejs\node.exe**. A preparação usa as identidades Windows dedicadas de autoridade e executor, com SIDs do novo host, ACLs e diretórios privados sob ProgramData. A validação de banco depende do PostgreSQL 17 local, das roles de ensaio e do HBA efetivo. Docker e WSL integram a validação de isolamento. Credenciais, sessões, backups, registros de coleta e configurações da máquina original ficam fora do Git.

A coleta bilateral complementar da Etapa 14 segue pendente. Retome em dois consoles, um para cada identidade dedicada, a partir do ensaio complementar de threads acima. Execute **coletar-threads-etapa14.ps1** nas duas identidades com o mesmo identificador de ensaio e preserve os dois JSONs nas respectivas pastas privadas. Entregue-os ao consolidador **atestar-isolamento-processos-etapa14.mjs** junto com a evidência original mantida no registro administrativo. A decisão depende da cobertura completa de threads e das negativas cruzadas. A homologação de arquivos, Docker, WSL e da composição simulada sob as identidades protegidas também permanece pendente.
