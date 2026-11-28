param([Parameter(Mandatory=$true)][uint32[]]$Alvos,[switch]$NodeInerte,[switch]$SomenteDescritores,
    [string]$CriadoUtcEsperado,[uint32]$ThreadInicial,[switch]$TodasThreads)
$ErrorActionPreference = 'Stop'
$fonte = @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Principal;
using Microsoft.Win32.SafeHandles;
public static class MagikaDiagnostico_TIPO {
    public sealed class Processo : SafeHandleZeroOrMinusOneIsInvalid {
        private Processo() : base(true) {}
        protected override bool ReleaseHandle() { return CloseHandle(handle); }
    }
    [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
    static extern Processo OpenProcess(uint access, [MarshalAs(UnmanagedType.Bool)]bool inherit, uint pid);
    [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
    static extern Processo OpenThread(uint access, [MarshalAs(UnmanagedType.Bool)]bool inherit, uint tid);
    [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
    static extern bool CloseHandle(IntPtr h);
    [DllImport("advapi32.dll", SetLastError=true)]
    static extern bool GetKernelObjectSecurity(Processo h, uint info, byte[] sd, uint size, out uint needed);
    [DllImport("advapi32.dll", SetLastError=true)]
    static extern bool GetTokenInformation(IntPtr token, int kind, IntPtr data, int size, out int needed);
    [DllImport("advapi32.dll", SetLastError=true)]
    static extern bool OpenProcessToken(Processo process, uint access, out Processo token);
    public static int Testar(uint pid, uint access) {
        using (Processo h = OpenProcess(access, false, pid)) {
            int error = Marshal.GetLastWin32Error();
            return h.IsInvalid ? (error == 0 ? -1 : error) : 0;
        }
    }
    public static int TestarThread(uint tid, uint access) {
        using (Processo h = OpenThread(access, false, tid)) {
            int error = Marshal.GetLastWin32Error();
            return h.IsInvalid ? (error == 0 ? -1 : error) : 0;
        }
    }
    public static byte[] Descritor(uint id, bool thread) {
        using (Processo h = thread ? OpenThread(0x20000, false, id) : OpenProcess(0x20000, false, id)) {
            int error = Marshal.GetLastWin32Error();
            if (h.IsInvalid) throw new Win32Exception(error);
            uint n;
            if (!GetKernelObjectSecurity(h, 7, null, 0, out n) && Marshal.GetLastWin32Error() != 122)
                throw new Win32Exception(Marshal.GetLastWin32Error());
            byte[] b = new byte[n];
            if (!GetKernelObjectSecurity(h, 7, b, n, out n))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            return b;
        }
    }
    public static byte[] DaclPadrao(IntPtr token) {
        int n;
        if (!GetTokenInformation(token, 6, IntPtr.Zero, 0, out n) && Marshal.GetLastWin32Error() != 122)
            throw new Win32Exception(Marshal.GetLastWin32Error());
        IntPtr b = Marshal.AllocHGlobal(n);
        try {
            if (!GetTokenInformation(token, 6, b, n, out n))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            IntPtr acl = Marshal.ReadIntPtr(b);
            if (acl == IntPtr.Zero) return null;
            byte[] result = new byte[(ushort)Marshal.ReadInt16(acl, 2)];
            Marshal.Copy(acl, result, 0, result.Length);
            return result;
        } finally { Marshal.FreeHGlobal(b); }
    }
    public static string Integridade(uint pid) {
        using (Processo h = OpenProcess(0x1000, false, pid)) {
            int error = Marshal.GetLastWin32Error();
            if (h.IsInvalid) throw new Win32Exception(error);
            Processo token;
            if (!OpenProcessToken(h, 8, out token)) throw new Win32Exception(Marshal.GetLastWin32Error());
            using (token) {
                int n;
                if (!GetTokenInformation(token.DangerousGetHandle(), 25, IntPtr.Zero, 0, out n)
                    && Marshal.GetLastWin32Error() != 122) throw new Win32Exception(Marshal.GetLastWin32Error());
                IntPtr b = Marshal.AllocHGlobal(n);
                try {
                    if (!GetTokenInformation(token.DangerousGetHandle(), 25, b, n, out n))
                        throw new Win32Exception(Marshal.GetLastWin32Error());
                    return new SecurityIdentifier(Marshal.ReadIntPtr(b)).Value;
                } finally { Marshal.FreeHGlobal(b); }
            }
        }
    }
}
'@
$sha = [Security.Cryptography.SHA256]::Create()
try { $hash = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($fonte))).Replace('-', '') }
finally { $sha.Dispose() }
$nomeTipo = "MagikaDiagnostico_$hash"
$tipo = $nomeTipo -as [type]
if (!$tipo) {
    Add-Type -TypeDefinition ($fonte.Replace('MagikaDiagnostico_TIPO', $nomeTipo))
    $tipo = $nomeTipo -as [type]
}
function Mostrar-Aces($Acl) {
    if ($null -eq $Acl) { return 'DACL_NULA' }
    if (!$Acl.Count) { return 'DACL_VAZIA' }
    foreach ($ace in $Acl) {
        if ($ace -is [Security.AccessControl.KnownAce]) {
            '{0}|{1}|0x{2:X8}|{3}' -f $ace.AceType,$ace.SecurityIdentifier.Value,$ace.AccessMask,$ace.AceFlags
        } else { 'ACE não interpretada: '+$ace.AceType }
    }
}
$eu = [Security.Principal.WindowsIdentity]::GetCurrent()
[pscustomobject]@{ Tipo='TokenObservador'; Nome=$eu.Name; SID=$eu.User.Value; PID=$PID } | ConvertTo-Json -Compress
& "$env:SystemRoot\System32\whoami.exe" /groups /fo csv /nh |
    ConvertFrom-Csv -Header Nome,Tipo,SID,Atributos | Select-Object SID,Atributos |
    ForEach-Object { $_ | ConvertTo-Json -Compress }
& "$env:SystemRoot\System32\whoami.exe" /priv /fo csv /nh |
    ConvertFrom-Csv -Header Privilegio,Descricao,Estado | Select-Object Privilegio,Estado |
    ForEach-Object { $_ | ConvertTo-Json -Compress }
try {
    $bytes = $tipo::DaclPadrao($eu.Token)
    $acl = if ($bytes) { [Security.AccessControl.RawAcl]::new($bytes,0) } else { $null }
    [pscustomobject]@{ Tipo='DaclPadraoToken'; ACEs=@(Mostrar-Aces $acl) -join '; ' } | ConvertTo-Json -Compress
} catch { Write-Warning ("DACL padrão indisponível: "+$_.Exception.GetBaseException().Message) }
if ($NodeInerte) {
    if ($eu.Name.Split('\')[-1] -notin @('magika_autoridade14','magika_executor14')) {
        throw 'Inicie o Node inerte no console de uma identidade dedicada.'
    }
    $p = Start-Process -FilePath 'C:\Program Files\nodejs\node.exe' -ArgumentList @('--eval','"setTimeout(()=>{},600000)"') -WorkingDirectory "$env:SystemRoot\System32" -WindowStyle Hidden -PassThru
    [pscustomobject]@{ Tipo='NodeInerte'; PID=$p.Id; SID=$eu.User.Value; ExpiraEmMinutos=10 } | ConvertTo-Json -Compress
    $Alvos += [uint32]$p.Id
}
$direitos = [ordered]@{
    PROCESS_VM_READ=0x10; PROCESS_VM_WRITE=0x20; PROCESS_VM_OPERATION=0x08
    PROCESS_DUP_HANDLE=0x40; PROCESS_TERMINATE=0x01; WRITE_DAC=0x40000; WRITE_OWNER=0x80000
}
foreach ($alvo in $Alvos | Select-Object -Unique) {
    $processo = Get-CimInstance Win32_Process -Filter "ProcessId=$alvo"
    if (!$processo) { Write-Warning "PID $alvo ausente; resultado inconclusivo."; continue }
    if ($CriadoUtcEsperado -and $processo.CreationDate.ToUniversalTime().ToString('o') -cne $CriadoUtcEsperado) {
        throw "PID $alvo tem outra data de criação."
    }
    $donoToken = $null
    try { $donoToken = Invoke-CimMethod -InputObject $processo -MethodName GetOwnerSid }
    catch { Write-Warning "SID do PID $alvo indisponível para o observador." }
    [pscustomobject]@{ Tipo='Alvo'; PID=$alvo; Nome=$processo.Name; Pai=$processo.ParentProcessId
        Sessao=$processo.SessionId; Criado=$processo.CreationDate; SIDToken=$donoToken.Sid } | ConvertTo-Json -Compress
    try {
        $sd = [Security.AccessControl.RawSecurityDescriptor]::new($tipo::Descritor($alvo,$false),0)
        [pscustomobject]@{ Tipo='Descritor'; PID=$alvo; Proprietario=$sd.Owner.Value; Grupo=$sd.Group.Value
            Controle=$sd.ControlFlags; ACEs=@(Mostrar-Aces $sd.DiscretionaryAcl) -join '; ' } | ConvertTo-Json -Compress
    } catch { Write-Warning ("READ_CONTROL indisponível no PID "+$alvo+": "+$_.Exception.GetBaseException().Message) }
    try {
        [pscustomobject]@{ Tipo='Integridade'; PID=$alvo; SID=$tipo::Integridade($alvo) } |
            ConvertTo-Json -Compress
    } catch { Write-Warning ("Token indisponível no PID "+$alvo+": "+$_.Exception.GetBaseException().Message) }
    if ($SomenteDescritores) { continue }
    $resultados = foreach ($direito in $direitos.GetEnumerator()) {
        $erro = $tipo::Testar($alvo,$direito.Value)
        $estado = switch ($erro) { 0 {'Concedido'} 5 {'Negado'} default {'Inconclusivo'} }
        [pscustomobject]@{ Tipo='Handle'; PID=$alvo; Direito=$direito.Key; Estado=$estado; Win32=$erro }
    }
    $depois = Get-CimInstance Win32_Process -Filter "ProcessId=$alvo"
    if (!$depois -or $depois.CreationDate -ne $processo.CreationDate) {
        Write-Warning "PID $alvo mudou durante a coleta. Desconsidere seus resultados."
    } else { $resultados | ForEach-Object { $_ | ConvertTo-Json -Compress } }
    if (($ThreadInicial -or $TodasThreads) -and $depois -and $depois.CreationDate -eq $processo.CreationDate) {
        $filtro = "ProcessHandle='$alvo'"
        $threads = @(Get-CimInstance Win32_Thread -Filter $filtro)
        if (!$threads.Count -or ($ThreadInicial -and $ThreadInicial -notin $threads.Handle)) {
            throw "Threads esperadas ausentes no PID $alvo."
        }
        $direitosThread = [ordered]@{
            THREAD_TERMINATE=1; THREAD_SUSPEND_RESUME=2; THREAD_GET_CONTEXT=8; THREAD_SET_CONTEXT=16
            THREAD_SET_INFORMATION=32; THREAD_SET_THREAD_TOKEN=128; WRITE_DAC=0x40000; WRITE_OWNER=0x80000
        }
        foreach ($thread in $threads) {
            $tid = [uint32]$thread.Handle
            try {
                $sdThread = [Security.AccessControl.RawSecurityDescriptor]::new($tipo::Descritor($tid,$true),0)
                [pscustomobject]@{ Tipo='DescritorThread'; PID=$alvo; TID=$tid
                    Proprietario=$sdThread.Owner.Value; ACEs=@(Mostrar-Aces $sdThread.DiscretionaryAcl) -join '; ' } |
                    ConvertTo-Json -Compress
            } catch { Write-Verbose "READ_CONTROL indisponível na TID $tid." }
            $leituras = foreach ($direito in $direitosThread.GetEnumerator()) {
                [pscustomobject]@{ Tipo='Thread'; PID=$alvo; TID=$tid; Inicial=($tid -eq $ThreadInicial)
                    Direito=$direito.Key; Win32=$tipo::TestarThread($tid,$direito.Value) }
            }
            $atual = Get-CimInstance Win32_Thread -Filter "$filtro AND Handle='$tid'"
            if ($atual) { $leituras | ForEach-Object { $_ | ConvertTo-Json -Compress } }
            else { Write-Warning "TID $tid desapareceu durante a coleta." }
        }
    }
}
