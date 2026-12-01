# Isolamento de processos da Etapa 14

O ensaio bilateral anterior registrou 222 controles positivos, 158 acessos cruzados, 142 negativas corretas e 16 concessões de `THREAD_GET_CONTEXT` nas threads posteriores. O processo principal e a thread inicial passaram. O token ainda incluía a ACE do SID de logon compartilhado, e o primeiro descendente criado pelo Node recebeu essa ACE.

A correção cria o Node suspenso, com DACL explícita do processo e da thread inicial. O lançador compara os identificadores dos tokens primários antes de modificar a DACL padrão do token do filho. Confere a DACL gravada e só então retoma a thread. Uma falha nessa sequência encerra o processo criado e confirma a saída. O caminho exercitado usa `CreateProcessW`, `OpenProcessToken` e `SetTokenInformation` sob o token local sem elevação. O console mantém seu token original.

O lançador cria um evento anônimo herdável de prova. Um controle positivo compara o evento com sua duplicata local. Ainda com o filho suspenso, a sonda verifica se o mesmo evento aparece na tabela de handles do filho. O ambiente inicial contém apenas `SystemRoot`.

O ensaio local com Node inerte registrou 14 descritores no processo principal e 13 no filho, incluindo suas threads. Todos tinham o proprietário esperado e nenhum incluía a ACE compartilhada. Os 214 controles positivos passaram. Esses resultados não constituem evidência cruzada sob as identidades dedicadas.

## Regressão bilateral

Em cada identidade, publique e use a mesma versão dos três scripts listados no relatório. Lance com `-ComFilhoInerte` e passe o manifesto JSON a `coletar-isolamento-processos-etapa14.ps1`. Execute com o manifesto local e com o manifesto do outro console, enquanto os alvos estiverem vivos. Preserve as duas saídas JSON de cada console. O resultado é por alvo. A aprovação depende do PID, do horário de criação, do SID e de todos os resultados esperados. Se o provedor CIM não informar o SID do processo protegido ao observador cruzado, a coleta classifica o alvo como inconclusivo. Combine o PID e o horário de criação com uma atestação independente do SID antes de aprovar.

## Fronteiras restantes

No ensaio histórico, os logs originais foram recontados por PowerShell e pelo consolidador. Foram confirmados 428 controles próprios com Win32 0, 300 negativas cruzadas com Win32 5 e nenhuma concessão cruzada. A correlação por PID, criação, pai, SID e descritores próprios passou. A classificação desse ensaio histórico permanece inconclusiva porque 16 TIDs do controle próprio não possuem medição cruzada. Todos os TIDs cruzados estão presentes no controle próprio. Os logs não demonstram por que os conjuntos diferem.

Os identificadores dos processos e das threads, os nomes dos logs e seus hashes ficam no registro administrativo local.

A evidência complementar deve capturar as threads iniciais e posteriores em uma janela coordenada sob as duas identidades, registrando a enumeração antes e depois das sondagens. Preserve o ensaio original e limite a nova coleta à lacuna de cobertura de threads.

### Ensaio complementar de threads

A sonda anterior usou `Win32_Thread` com filtro de PID e repetiu a consulta por TID após cada conjunto de oito aberturas. Os logs originais registraram quatro negativas de acesso ao token e quatro ao descritor do processo, sem avisos de desaparecimento de TID. Assim, o material original não distingue uma diferença na enumeração inicial de uma mudança ocorrida entre as observações próprias e cruzadas.

`coletar-threads-etapa14.ps1` inicia o Node e um descendente inertes, com quatro workers JavaScript de vida longa em cada processo. Uma barreira TCP em loopback troca somente manifestos e estados do ensaio. As duas identidades terminam a enumeração inicial antes das sondagens, e ambas terminam as sondagens antes da enumeração final. A sondagem usa `OpenThread` separadamente para cada direito e fecha imediatamente qualquer handle. Cada coleta é gravada uma vez na pasta privada do observador.

A fonte principal de cobertura é o snapshot x64 de `SystemProcessInformation` com TID e criação da thread. A coleta também registra a projeção CIM para explicar diferenças entre os enumeradores. Em teste local sob um único token, os dois métodos listaram os mesmos 17 TIDs do pai e 16 TIDs do descendente. Um segundo teste local encontrou conjuntos estáveis e 264 controles positivos. Na janela bilateral complementar, as projeções CIM e os snapshots nativos concordaram.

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

### Resultado bilateral complementar

O ensaio `9d6a22787c524607a26bec727f576e75` foi aprovado pelo consolidador (saída 0), conforme confirmação administrativa. Foram 528 controles próprios, 528 negativas cruzadas, nenhuma concessão indevida, nenhum problema e cobertura integral. As 16 comparações CIM e nativas concordaram. A administração conferiu quatro hashes SHA-256 e confirmou os dois SIDs. O ensaio histórico permanece inconclusivo, com 428 controles próprios, 300 negativas cruzadas e 16 TIDs sem medição cruzada. Os totais pertencem a janelas distintas. A regressão passou de 155 para 157 testes aprovados com os casos de IPC.

### Procedimento historico de IPC com spawn convencional

O servidor delegado recebe configuração, rotação e revogação por stdin. O HTTP em loopback autentica a posse do bearer com escopo e validade. A restrição por identidade depende da entrega do bearer e da proteção dos processos que o detêm. O servidor delegado mantém o listener após EOF, comportamento usado pelo runner local. O ensaio inerte encerra o listener após EOF.

O launcher aplica e confere a DACL padrão do token primário antes de retomar o Node. A prova atual verifica um evento no slot esperado. A herança está desabilitada e falta preparar stdin redirecionado. A DACL padrão do filho não se aplica retroativamente a objetos IPC criados pelo supervisor.

Abra dois consoles com as identidades dedicadas, sem elevação, na raiz de uma cópia verificada. Execute no primeiro:

```powershell
node .\database\admin\ensaiar-ipc-etapa14.mjs manual
```

Passe somente a porta do evento `pronto` para o outro console. Execute a sonda no prazo e pressione Enter no primeiro console após seu retorno. Inverta os papéis e repita.

```powershell
$porta = [int](Read-Host 'Porta do outro console')
node .\database\admin\ensaiar-ipc-etapa14.mjs sondar $porta
node .\database\admin\ensaiar-ipc-etapa14.mjs eof
node .\database\admin\ensaiar-ipc-etapa14.mjs abrupto
```

Execute os modos eof e abrupto em ambos os consoles. Exija HTTP 200 com o identificador esperado, duas negativas 401 locais e duas cruzadas por direção (sem bearer e com bearer incorreto), stdout do filho limitado à porta, stderr vazio, término confirmado e ECONNREFUSED após cada encerramento. O marcador segue por stdin, com ambiente vazio e somente o script e o modo nos argumentos do filho.

Em cada console, lance o controle de processo. Troque somente os manifestos públicos enquanto os processos estiverem vivos.

```powershell
$meu = & .\database\admin\iniciar-node-protegido-etapa14.ps1 -ComFilhoInerte -DuracaoSegundos 300
$meu
$outro = Read-Host 'Cole o manifesto publico da outra identidade'
& .\database\admin\coletar-isolamento-processos-etapa14.ps1 -ManifestoJson $meu
& .\database\admin\coletar-isolamento-processos-etapa14.ps1 -ManifestoJson $outro
```

Correlacione SID, PID, criação e parentesco. Exija `HerancaMarcador = Ausente`, controles próprios Win32 0 e negativas cruzadas Win32 5, inclusive para PROCESS_DUP_HANDLE e PROCESS_VM_READ. Concessão cruzada reprova. Desaparecimento, reutilização ou falha de correlação tornam a coleta inconclusiva.

A rodada de transporte usa spawn comum. A homologação da composição protegida exige entregar marcadores por stdin com seleção explícita de handles, verificar as negativas de acesso aos endpoints IPC, medir a herança no destinatário e em descendentes, conferir argumentos, ambiente e saídas e observar o comportamento após perder cada processo. Arquivos, Docker, WSL e composição simulada permanecem pendentes.


### Procedimento atual do IPC protegido

O launcher inicia o supervisor com DACL explícita de processo e thread. O supervisor relê a DACL do próprio processo e a DACL padrão de seu token. Cria três pipes anônimos e audita os seis endpoints. O destinatário nasce suspenso, vinculado no ato de criação ao job de limpeza e com stdin, stdout e stderr na lista explícita de handles. A retomada exige conferir os objetos herdados, a ausência da sentinela, os descritores de processo e thread e a DACL padrão do token corrigida. Fechar o último handle do job encerra sua árvore.

A sonda gera um marcador de 256 bits e o entrega por stdin. A prova de herança compara os objetos IPC com entradas de tipo e máscara compatíveis no snapshot x64 de um descendente observado. A conclusão cobre herança direta dos handles selecionados naquele descendente e naquela janela. O HTTP autentica a posse do bearer. A fronteira Windows é medida pelos descritores dos endpoints e pelos acessos cruzados aos processos que detêm os handles.

O contrato de EOF do servidor delegado permanece vigente. O runner local entrega sua configuração com `stdin.end()` e continua usando o servidor. O runner positivo mantém stdin aberto para rotação. O modo inerte protegido encerra o listener em EOF.

#### 1. Publicação protegida

Na raiz do workspace revisado, valide a branch, o estado do Git e o inventário de dez dependências. A publicação aceita somente alterações locais do conjunto da revisão e recusa alterações staged ou fora desse conjunto. O primeiro comando não acessa ProgramData. Depois da revisão, execute o segundo comando em PowerShell administrativo. Esta etapa usa Windows x64, Windows PowerShell e o Node em `C:\Program Files\nodejs\node.exe`. O transporte publicado usa os módulos nativos do Node.

```powershell
& .\database\admin\publicar-ipc-protegido-etapa14.ps1 -SomenteVerificar
& .\database\admin\publicar-ipc-protegido-etapa14.ps1
```

A publicação usa diretório novo e cópia sem sobrescrita. Confere SHA-256 na origem e no destino, proprietário administrativo, DACL canônica, ausência de pontos de redirecionamento e de direitos de escrita fora de SYSTEM e Administradores. A conferência abrange a raiz de código, os diretórios novos e todos os arquivos publicados. Se a versão existir ou a auditoria falhar, interrompa a homologação dessa versão. Os scripts não reconfiguram permissões.

#### 2. Rodada bilateral automática

Gere um ID novo com `[guid]::NewGuid().ToString('N')`. Execute o bloco nos dois consoles dedicados, sem elevação, usando o mesmo ID e a mesma porta de coordenação. O comando pode ser iniciado primeiro na autoridade ou no executor.

```powershell
Set-Location (Join-Path $env:ProgramData 'Magika\IntegracaoEtapa14\codigo\ipc-protegido-v3')
$ensaio = Read-Host 'ID comum de 32 digitos hexadecimais'
& .\database\admin\coordenar-ipc-protegido-etapa14.ps1 -Ensaio $ensaio -Porta 51429
```

A barreira adapta o enquadramento Ensaio/Fase/Dados e os papéis TCP em loopback do ensaio de threads. Sincroniza o início e troca somente o manifesto público com os PIDs, horários, porta e rota inerte. O bearer fica nos processos da sonda. O TCP de coordenação não autentica o SID do peer. A decisão usa os registros próprios, as duas medições independentes e a correlação temporal. Interferência que impeça essa correlação deixa a rodada inconclusiva. O coordenador entrega os caminhos do JSONL e da observação na pasta privada de cada identidade, após aguardar o evento terminal ou o prazo.

Separe os quatro arquivos da nova rodada na pasta de revisão. Use os SIDs já registrados como entrada independente do classificador.

```powershell
$pasta = Read-Host 'Pasta dos quatro arquivos desta rodada'
$logA = Join-Path $pasta 'autoridade.jsonl'
$logE = Join-Path $pasta 'executor.jsonl'
$obsA = Join-Path $pasta 'autoridade-observacao.json'
$obsE = Join-Path $pasta 'executor-observacao.json'
$sidA = Read-Host 'SID completo da autoridade'
$sidE = Read-Host 'SID completo do executor'
node .\database\admin\classificar-ipc-protegido-etapa14.mjs $logA $logE $obsA $obsE $sidA $sidE
```

Espere 42 aberturas próprias Win32 0, 42 negativas cruzadas Win32 5 e duas negativas HTTP cruzadas por direção. O coletor registra os pais antes e depois de cada medição. Na sonda HTTP, confirma também o PID do listener antes e depois das chamadas à rota válida. Para aprovar, os dois eventos finais precisam repetir SID, ensaio, PIDs e tempos de criação dos três papéis. A concessão cruzada, o sucesso HTTP sem autenticação e a herança direta indevida reprovam quando correlacionados, ainda que faltem outros registros. Uma lacuna sem violação demonstrada resulta em Inconclusivo. Os códigos de saída são 0, 1 e 2 para Aprovado, Reprovado e Inconclusivo.

#### 3. Ciclo de vida por identidade

Execute o bloco a seguir em cada console dedicado. Identificadores de ciclo de vida são independentes da rodada bilateral. No timeout, confira ausência de prontidão, código 1, término do destinatário e fechamento do job. Na falha de criação, confira Win32 2, ausência de criação e fechamento do job. Em ambos os casos, o registro local mantém classificação Inconclusivo para homologação bilateral. Na perda do supervisor, o verificador segura handles dos três processos com criação e SID verificados antes de encerrar o supervisor. Exige sinalização dos três handles e recusa TCP. Uma consulta distingue ausência, reutilização de PID, acesso negado e falha. Nenhuma falha de consulta é aceita como prova de saída.

```powershell
. .\database\admin\observar-processo-ipc-etapa14.ps1
foreach ($cenario in 'normal','abrupto','timeout','falha','supervisor') {
  $id = [guid]::NewGuid().ToString('N')
  $rodada = & .\database\admin\iniciar-node-protegido-etapa14.ps1 -EnsaioIpc $id -CenarioIpc $cenario -AcompanharSupervisor
  try {
    $null = Wait-RegistroSupervisorIpcEtapa14 $rodada
    $limite = [datetime]::UtcNow.AddSeconds(30)
    $esperado = if ($cenario -eq 'supervisor') { 'pronto' } else { 'limpo' }
    do {
      $ultimo = Get-Content -LiteralPath $rodada.Registro -Tail 1 | ConvertFrom-Json
      if ($ultimo.evento -in @($esperado,'falha')) { break }
      Start-Sleep -Milliseconds 150
    } until ([datetime]::UtcNow -gt $limite)
    if ($ultimo.evento -ne $esperado -or $ultimo.ensaio -ne $id -or
        $ultimo.sid -ne $rodada.SID -or $ultimo.supervisorPID -ne $rodada.SupervisorPID -or
        $ultimo.supervisorCriadoUtc -cne $rodada.SupervisorCriadoUtc) {
      throw "Cenario inconclusivo: $cenario"
    }
    if ($cenario -eq 'supervisor') {
      $perda = Invoke-PerdaSupervisorIpcEtapa14 $ultimo $rodada.SupervisorPID
      $perda | ConvertTo-Json -Compress -Depth 4
      if (!$perda.verificacaoCompleta -or !$rodada.Controle.Wait(5000)) { throw 'Perda do supervisor inconclusiva.' }
    } else {
      if (!$rodada.Controle.Wait(5000) -or $rodada.Controle.ExitCode() -ne 0 -or
          !$ultimo.recursosFechados -or !$ultimo.jobFechado) { throw 'Limpeza inconclusiva.' }
      if ($cenario -in 'normal','abrupto') {
        $saidaNode = if ($cenario -eq 'normal') { 0 } else { 1 }
        if ($ultimo.saida -ne $saidaNode -or !$ultimo.destinatarioEncerrado -or
            !$ultimo.descendenteEncerrado -or !$ultimo.portaLiberada) { throw 'Saida da arvore inconclusiva.' }
      }
      if ($cenario -eq 'timeout' -and (!$ultimo.timeout -or !$ultimo.semProntidao -or
          !$ultimo.destinatarioEncerrado -or $ultimo.saida -ne 1)) { throw 'Timeout inconclusivo.' }
      if ($cenario -eq 'falha' -and ($ultimo.win32 -ne 2 -or $ultimo.destinatarioCriado -ne $false)) {
        throw 'Falha de criacao inconclusiva.'
      }
    }
    Get-Content -LiteralPath $rodada.Registro
  } finally {
    try { $null = $rodada.Controle.Stop() } finally { $rodada.Controle.Dispose() }
  }
}
```

Para reproduzir os cinco cenários nativos localmente, execute `& .\database\admin\testar-ipc-protegido-local.ps1`. A regressão JavaScript usa `npm.cmd test`. A aprovação desta composição exige a execução sob os dois SIDs dedicados e os registros da janela bilateral e do ciclo de vida.

### Investigação da primeira rodada do IPC protegido

A versão imutável `ipc-protegido-v2` iniciou o supervisor com `-File`, ambiente explícito contendo apenas SystemRoot, TEMP e TMP, e sem canal de diagnóstico antes do JSONL. A configuração de execução feita apenas no escopo Process vive em PSExecutionPolicyPreference, que esse ambiente omite. O filho recua para a política efetiva dos outros escopos. No teste local, o escopo Process mudou de RemoteSigned para Undefined e a efetiva permaneceu RemoteSigned, por causa de CurrentUser. Com Restricted efetiva no filho, o script foi bloqueado, retornou saída 1 e não criou JSONL. Essa reprodução identifica o defeito de propagação. O diagnóstico histórico ainda depende da política efetiva das duas contas, pois a saída original não foi registrada.

O teste local original compilava o mesmo C# dentro de `testar-ipc-protegido-local.ps1`, recebia o caminho do registro por argumento e usava o diretório temporário da conta local. O supervisor publicado executa `iniciar-node-protegido-etapa14.ps1`, verifica a identidade dedicada, lê o C# em caminho relativo a PSScriptRoot, compila com Add-Type e resolve o caminho privado via CommonApplicationData. Os cinco cenários locais exercitam a composição nativa com outro ponto de entrada e outra política de usuário.

A correção no workspace passa ao host a política efetiva do console por `-ExecutionPolicy`, no escopo Process. MachinePolicy e UserPolicy mantêm precedência. O coordenador conserva o handle da instância criada para obter PID, horário e saída mesmo após término rápido, e encerra somente essa instância se o prazo de prontidão expirar. O código 1 sem primeiro registro é uma falha anterior ao diagnóstico do script ou outra falha de host. As saídas instrumentadas identificam identidade (20), fonte nativa (21), Add-Type (22), caminhos (23), entrada no IPC (24), TEMP/TMP privado (25) e encerramento pelo coordenador (26). O diagnóstico contém somente metadados e códigos. O prazo de 15 segundos permanece.

#### Sonda manual da versão v2, sem iniciar IPC

Execute em cada console dedicado, sem elevação. A sonda escreve um script temporário sem segredos no temp da própria identidade, reproduz o ambiente mínimo de v2 e compara dois hosts PowerShell. Compile a fonte pública já publicada dentro da sonda. Nenhum comando chama o launcher publicado ou gera um bearer.

```powershell
Get-ExecutionPolicy -List
$conta = [Security.Principal.WindowsIdentity]::GetCurrent().Name.Split('\')[-1]
$perfil = switch ($conta) { magika_autoridade14 {'autoridade'} magika_executor14 {'executor'} default {throw 'Conta inesperada'} }
$base = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'Magika\IntegracaoEtapa14'
$publicado = Join-Path $base 'codigo\ipc-protegido-v2\database\admin'
$privado = Join-Path $base "$perfil\temp"
Get-Item -LiteralPath (Join-Path $publicado 'iniciar-node-protegido-etapa14.ps1') -Stream Zone.Identifier -ErrorAction SilentlyContinue
$sonda = Join-Path $privado ("diagnostico-bootstrap-" + [guid]::NewGuid().ToString('N') + ".ps1")
$script = @'
param([string]$Publicado)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$fase = 'caminhos'
try {
  $paths = [bool]([Environment]::GetFolderPath('CommonApplicationData')) -and
           ($env:TEMP -eq $PSScriptRoot) -and ($env:TMP -eq $PSScriptRoot)
  if (!$paths) { throw 'Caminhos divergentes' }
  $fase = 'fonte'
  $fonte = [IO.File]::ReadAllText((Join-Path $Publicado 'iniciar-node-protegido-etapa14.ps1'))
  $bloco = [regex]::Match($fonte, "(?ms)^\x24fonte = @'\r?\n(.*?)\r?\n'@")
  if (!$bloco.Success) { throw 'Fonte ausente' }
  $cs = [IO.File]::ReadAllText((Join-Path $Publicado 'ipc-protegido-etapa14.cs'))
  $fase = 'AddType'
  Add-Type -TypeDefinition ($bloco.Groups[1].Value + [Environment]::NewLine + $cs)
  [pscustomobject]@{ Fase='Concluido'; Process=(Get-ExecutionPolicy -Scope Process).ToString()
    Efetiva=(Get-ExecutionPolicy).ToString(); Caminhos=$paths } | ConvertTo-Json -Compress
} catch {
  [pscustomobject]@{ Fase=$fase; Process=(Get-ExecutionPolicy -Scope Process).ToString()
    Efetiva=(Get-ExecutionPolicy).ToString(); Linguagem=$ExecutionContext.SessionState.LanguageMode.ToString() } |
    ConvertTo-Json -Compress
  exit 2
}
'@
$arq = [IO.File]::Open($sonda,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
try {
  $bytes = [Text.Encoding]::ASCII.GetBytes($script)
  $arq.Write($bytes,0,$bytes.Length)
} finally { $arq.Dispose() }
try {
  $hostPs = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
  $efetiva = (Get-ExecutionPolicy).ToString()
  foreach ($opcao in @('',"-ExecutionPolicy $efetiva")) {
    $info = [Diagnostics.ProcessStartInfo]::new($hostPs)
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.EnvironmentVariables.Clear()
    $info.EnvironmentVariables['SystemRoot'] = Split-Path ([Environment]::SystemDirectory)
    $info.EnvironmentVariables['TEMP'] = $privado
    $info.EnvironmentVariables['TMP'] = $privado
    $info.Arguments = '-NoProfile -NonInteractive {0} -File "{1}" -Publicado "{2}"' -f $opcao,$sonda,$publicado
    $proc = [Diagnostics.Process]::Start($info)
    try {
      $out = $proc.StandardOutput.ReadToEndAsync()
      $err = $proc.StandardError.ReadToEndAsync()
      if (!$proc.WaitForExit(15000)) { $proc.Kill(); $null = $proc.WaitForExit(5000); throw 'Sonda sem resposta' }
      [pscustomobject]@{ Opcao=$opcao; Saida=$proc.ExitCode; Diagnostico=$out.Result.Trim()
        ErroPolitica=($err.Result -match 'PSSecurityException|UnauthorizedAccess') }
    } finally { $proc.Dispose() }
  }
} finally { Remove-Item -LiteralPath $sonda }
```

Se o modo v2 retornar 1 com erro de política e o modo explícito concluir com código 0 e Add-Type compilado, a perda do escopo Process isola a causa nessa identidade. Se ambos retornarem erro antes do script, confira os escopos de política superiores e Zone.Identifier. Se o script registrar uma fase, use o estágio relatado para distinguir caminho, fonte e compilação.

#### Consulta somente leitura do ensaio malsucedido

Ainda no console dedicado, consulte apenas o supervisor que corresponde ao identificador e ao caminho publicado. A consulta não imprime a linha de comando nem encerra processos.

```powershell
$id = '8f3c71a9e2644db0b582d9176ac04e35'
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$launcher = Join-Path $publicado 'iniciar-node-protegido-etapa14.ps1'
$padrao = '(?i)-File\s+"' + [regex]::Escape($launcher) + '"\s+-EnsaioIpc\s+' + $id + '\b.*\s-SupervisorIpc(?:\s|$)'
$alvos = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction Stop |
  Where-Object { $_.CommandLine -match $padrao })
if (!$alvos.Count) { 'Nenhum supervisor correlacionavel visivel agora' }
foreach ($alvo in $alvos) {
  $dono = Invoke-CimMethod -InputObject $alvo -MethodName GetOwnerSid -ErrorAction Stop
  [pscustomobject]@{ PID=$alvo.ProcessId; Pai=$alvo.ParentProcessId
    CriadoUtc=$alvo.CreationDate.ToUniversalTime().ToString('o')
    CorrelacaoSid=($dono.ReturnValue -eq 0 -and $dono.Sid -eq $sid) }
}
```

Uma consulta vazia descreve a observação atual. A versão v2 descartava o handle cedo e não oferece prova retrospectiva do código de saída ou da identidade de um PID reutilizado. Como RunIpc abre o JSONL antes de criar o Node, a ausência persistente nos dois caminhos esperados é compatível com uma falha anterior à criação do destinatário. Preserve qualquer processo ou evidência cuja identidade não possa ser correlacionada.

### Confirmação do bootstrap na ViniDesktop

A reprodução nas duas identidades dedicadas confirmou que o primeiro bloqueio de v2 era a perda da política Process. Com o ambiente mínimo, a política efetiva era Restricted e a execução do arquivo retornou 1. Com RemoteSigned explícito, o arquivo iniciou, em FullLanguage, e a sonda parou em caminhos. A consulta CIM não encontrou supervisores do ensaio antigo visíveis no momento da consulta.

A sonda individual local mostrou que GetFolderPath(CommonApplicationData) devolve uma string vazia com sucesso nesse ambiente. TEMP e TMP coincidiram com PSScriptRoot e nenhuma das três avaliações lançou exceção. PSScriptRoot nesse teste é a pasta temporária onde a sonda foi gravada. No supervisor real, PSScriptRoot é a pasta protegida do código e serve para resolver os arquivos publicados. A divergência entre código e temporário é esperada. Restaurar apenas ProgramData ou apenas ALLUSERSPROFILE não recuperou a resolução local. Add-Type compilou as duas fontes completas com o ambiente mínimo, sem essas variáveis.

A resolução vazia afeta também o bootstrap anterior quando ele consulta a pasta no supervisor. O ajuste resolve CommonApplicationData no lançador, passa a raiz absoluta como argumento reservado e deriva o caminho privado da identidade em cada processo. TEMP e TMP precisam corresponder ao destino derivado. Nenhuma variável adicional foi adicionada ao ambiente de produção.

Após a prontidão, uma exceção no coordenador agora aciona a parada somente pela instância retida e verifica a saída antes de liberar o handle. No caminho normal, o coordenador exige o evento limpo, o sinal do processo e a saída 0. A regressão de exceção após prontidão também espera pelos handles do destinatário e do descendente observados.

#### Sonda individual nas identidades dedicadas

Execute o conteúdo de `database/admin/sondar-bootstrap-ipc-etapa14.ps1` em cada console dedicado, sem elevação e sem parâmetros. Se o arquivo do workspace estiver acessível à identidade, execute diretamente:

```powershell
& .\database\admin\sondar-bootstrap-ipc-etapa14.ps1 | ConvertTo-Json -Depth 8
```

O padrão lê somente as fontes públicas de v2 e usa um arquivo temporário novo, excluído ao final, no temp da própria identidade. A sonda compara ambiente mínimo, somente ProgramData e somente ALLUSERSPROFILE. Se alguma avaliação lançar, registra o tipo e o HRESULT, sem imprimir mensagem de erro bruta. A sonda não inicia o supervisor, Node ou IPC e não altera a publicação.

A regressão local usa apenas fontes do workspace e o temp da conta local:

```powershell
& .\database\admin\sondar-bootstrap-ipc-etapa14.ps1 -Codigo .\database\admin -Temporario $env:TEMP -VerificarLocal
& .\database\admin\testar-ipc-protegido-local.ps1
npm.cmd test
```

### Evidência diagnóstica confirmada nas identidades dedicadas

A publicação administrativa isolada de `sonda-bootstrap-v1` foi validada por SHA-256, proprietários, DACLs e proteção dos ancestrais. Foram duas execuções por identidade, com três modos por execução, totalizando 12 cenários. Todos retornaram código 0, sem erro de política, com Process e política efetiva RemoteSigned e linguagem FullLanguage. CommonApplicationData retornou com sucesso uma string vazia em todos os modos. TEMP e TMP corresponderam ao temporário privado e ao PSScriptRoot da sonda. Leitura das fontes e Add-Type passaram em todos os cenários. ProgramData isolada e ALLUSERSPROFILE isolada produziram o mesmo resultado que o ambiente mínimo.

O ensaio `8f3c71a9e2644db0b582d9176ac04e35` continua **Inconclusivo**. As reproduções encerram a investigação dos dois obstáculos de bootstrap. A homologação bilateral corrigida é um ensaio novo. A v3 mantém SystemRoot, TEMP e TMP como ambiente explícito, passa a política efetiva ao host no escopo Process e recebe a raiz CommonApplicationData resolvida no lançador. Antes de compilar, o supervisor valida o TEMP e o TMP, compara o diretório temporário efetivo e recusa um temporário que seja ponto de redirecionamento.

Para aprovação bilateral de v3, cada observação deve conter `saidaSupervisor` com PID e criação da instância retida, código 0 e horário de observação igual ou posterior ao evento `limpo`. Um log de limpeza sem essa confirmação não aprova. Uma concessão cruzada, um sucesso HTTP sem autenticação ou uma herança indevida devidamente correlacionados ainda reprovam mesmo com lacunas. A proteção da herança cobre os handles selecionados no descendente observado.

### Ciclo de vida homologado na v3

A publicação protegida `ipc-protegido-v3` concluiu a homologação manual do ciclo de vida sob as duas identidades dedicadas, conforme os resultados informados. A autoridade aprovou 5 de 5 cenários e o executor aprovou 5 de 5. As dez verificações terminaram sem falhas.

| Cenário | Resultado nos dois lados |
| --- | --- |
| Encerramento normal | Destinatário com saída 0. |
| Encerramento abrupto | Destinatário com saída 1. |
| Timeout | Sem prontidão e encerramento confirmado. |
| Falha de criação | Win32 2 e destinatário não criado. |
| Perda do supervisor | Saída dos três processos confirmada pelos handles retidos, porta liberada e verificação completa. |

A aprovação cobre o ciclo de vida nas duas identidades. A classificação bilateral IPC da v3 depende da rodada coordenada e da análise dos quatro arquivos. Exige 42 aberturas próprias Win32 0, 42 negativas cruzadas Win32 5, duas negativas HTTP por direção e saída 0 de cada supervisor, confirmada pelo handle original e correlacionada ao evento limpo. O ensaio IPC original da v2 `8f3c71a9e2644db0b582d9176ac04e35` permanece Inconclusivo. Os resultados históricos de isolamento de processos e threads conservam suas classificações.

### Próxima homologação com PostgreSQL local

O workspace está na branch codex/continuidade-etapa14, sobre o checkpoint 2c57138. A revisão cobriu o launcher e o bootstrap, a cadeia de evidência, o classificador e o pré-voo dos dez hashes fixos. A regressão automatizada aprovou 165 testes. A porta TCP 55432 não apareceu em escuta na inspeção local e os pipes Docker docker_engine e dockerDesktopLinuxEngine estavam indisponíveis. O estado do cluster, dos papéis e das regras HBA permanece sem confirmação no runtime. Nenhum SQL foi executado e nenhum runner mutante foi iniciado.

O servidor simulado usa PostgreSQL em 127.0.0.1 e valida o padrão magika_adaptador_<8 hex>, o padrão do login magika_login_, a associação restrita ao papel magika_simulador, a ausência de poderes administrativos e EXECUTE na RPC privada. O runner positivo usa magika_adaptador_b178e92c como template, cria e remove banco e login e inicia a autoridade por spawn comum. A ponte de testes em composicao_workers_integracao.mjs apresenta uma lista de RPCs e usa SET ROLE e claims sintéticos em SQL administrativo. Essa ponte é uma referência de fluxo, com uma fronteira de confiança diferente da futura composição sob os SIDs dedicados. O administrador deve ficar separado da autoridade e do executor.

1. Concluir a rodada bilateral IPC da v3 com um novo ID. Consolidar os quatro arquivos e manter a prova de ciclo de vida como evidência independente.
2. O operador do Docker local deve confirmar o contêiner magika-postgres-auditoria e o bind de 55432. Em consulta somente leitura no banco de manutenção postgres, conferir a versão, a ordem das regras em pg_hba_file_rules, erros de parse, o último carregamento da configuração e a elegibilidade nominal de CONNECT dos papéis previstos. Esse catálogo descreve o arquivo HBA e não substitui uma tentativa real de conexão. Registrar o SQLSTATE e a origem observada no servidor para cada identidade numa fase autorizada, com um papel temporário aprovado. Usar uma operação inerte antes de qualquer RPC mutante.
3. Preparar em fase posterior um banco exclusivo magika_adaptador_<8 hex>, com origem limpa e migrações revisadas. Usar template0 ou um template comprovadamente sintético, depois de inventariar dependências de schema, papéis e fixtures. Evitar a cópia direta do banco usado como template pelo runner atual até confirmar sua origem e conteúdo. Identificar todos os destinos em que o login teria CONNECT por PUBLIC ou herança. Um nome novo e a ACL do banco novo não bloqueiam os bancos históricos. Se a configuração já vigente não delimitar a conexão aos destinos previstos, manter a composição bloqueada naquele cluster e avaliar um cluster local dedicado ao ensaio em uma aprovação separada.
4. Separar três responsabilidades. O orquestrador administrativo instala fixtures e coleta evidências pelo canal local privilegiado. A autoridade protegida usa somente o papel delegado do simulador e recebe a configuração por stdin protegido. O executor protegido recebe somente material do seu próprio escopo e acessa as RPCs mínimas por uma interface local de ensaio. Reaproveitar o servidor e o cliente WhatsApp simulados e os contratos de reivindicação, reconciliação e revogação. O caminho de ensaio deve operar com fixtures locais e sem habilitar o modo INTEGRACAO. A v3 de sonda inerte permanece publicada como fonte de evidência.
5. Projetar e verificar a entrega de autenticação entre os dois SIDs. A rodada da v3 usa marcadores por lado e sondagens cruzadas negativas. A barreira troca manifestos públicos. O próximo desenho precisa demonstrar entrega do bearer somente à autoridade e ao executor previstos, além de manter a senha do PostgreSQL restrita à autoridade que a usa. Preservar o contrato de EOF do servidor delegado e estabelecer um encerramento explícito, com revogação, validação do job e confirmação de porta e sessões liberadas.
6. Aplicar critérios de homologação sequenciais. Primeiro conexão local e recusa aos bancos históricos. Depois recusa de poderes e RPCs fora de escopo, 200 autorizado e 401 sem bearer ou com bearer inválido. Só então executar cenários mínimos de criação, inclusão e remoção simuladas, retomada de estado e limpeza restrita a IDs da fixture. Só remover os recursos descartáveis quando o operador confirmar os nomes e a ausência de sessões ativas.

#### Operações manuais e fronteira administrativa

O primeiro bloco é somente leitura e requer um operador já autorizado a usar o Docker local e o papel administrativo para metadados. O comando usa o pipe local. Se o da instalação for docker_engine, substitua o nome do pipe. Execute após o motor local estar disponível.

```powershell
$motor = 'npipe:////./pipe/dockerDesktopLinuxEngine'
docker.exe --host $motor ps --filter 'name=magika-postgres-auditoria' --format '{{.Names}} {{.Image}} {{.Ports}}'
@'
BEGIN READ ONLY;
SELECT version(), pg_conf_load_time();
SELECT rule_number, type, database, user_name, address, netmask, auth_method, error
FROM pg_hba_file_rules ORDER BY rule_number;
SELECT datname, datallowconn FROM pg_database WHERE NOT datistemplate ORDER BY datname;
ROLLBACK;
'@ | docker.exe --host $motor exec -i magika-postgres-auditoria psql -X -w -v ON_ERROR_STOP=1 -U postgres -d postgres
if ($LASTEXITCODE -ne 0) { throw 'Consulta local incompleta.' }
```

A abertura do Docker Desktop, se necessário, é uma ação do operador local. Em fase posterior, os comandos administrativos que precisam de revisão e aprovação explícita incluem CREATE DATABASE, CREATE ROLE, GRANT, aplicação de migrações e fixtures no destino novo e DROP DATABASE e DROP ROLE para a limpeza dos recursos descartáveis. Os testes de login com SQLSTATE e de recusa histórica devem ser executados manualmente nos dois consoles dedicados, com endpoint previamente conferido e sem acesso administrativo ao Docker para os workers. Nenhum comando de HBA faz parte desta etapa. Os runners run_transporte_simulador_positivo.mjs e run_login_simulador_local.ps1 fazem mutações e ficam reservados à fase aprovada de ensaio.

### Homologação real do transporte local nas contas dedicadas

O operador confirmou a rodada de IPC isolado `69a56f2f-8109-45e8-9571-9201f277d784` com `IPC_TESTE_OK` nas contas `magika_autoridade14` e `magika_executor14`.

Na rodada completa `9080aeca-4d1a-4429-9143-0f6ccc8f684b`, a autoridade registrou ACL do pipe validada, autenticação e permissões PostgreSQL, confirmação do próprio backend com uma vaga de conexão e abertura do listener HTTP. A autoridade e o executor retornaram `SAIDA_RUNNER=0`. A autoridade informou saída normal do servidor, recusa de conexão após o fechamento da porta e zero sessões do servidor.

Os três status HTTP individuais não ficaram registrados no console do executor. No código da rodada completa, o único caminho de sucesso do executor aguardava a consulta autenticada com resposta `disponivel: true`, a negativa sem bearer e a negativa com bearer inválido. As duas negativas exigiam HTTP 401. O cliente da consulta aceitava sucesso 2xx, e o servidor simulado respondia HTTP 200 naquele caminho. Assim, a sequência 200/401/401 é evidência inferida pelo fluxo e pelos códigos de saída. Os status individuais estão sem registro bruto disponível.

O launcher passou a capturar a saída do executor e exibir apenas registros previstos. O executor agora exige HTTP 200 exato na consulta, e o launcher exige os três registros em ordem antes de publicar sucesso. A alteração de exibição foi verificada por regressão com Node e Windows PowerShell 5.1.

O parecer técnico confirma os critérios da rodada local somente leitura. A consulta do ensaio completo executa `SELECT 1` no PostgreSQL e verifica o transporte simulado. Os cenários de criação, inclusão, remoção e retomada previstos no roteiro têm escopo próprio. O modo `INTEGRACAO` permanece bloqueado até aprovação final.
