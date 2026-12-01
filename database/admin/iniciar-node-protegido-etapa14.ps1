[CmdletBinding()]
param(
    [ValidateRange(5, 600)][int]$DuracaoSegundos = 300,
    [switch]$ComFilhoInerte,
    [switch]$ThreadsEstaveis,
    [switch]$UsarExecutavelInexistente,
    [ValidatePattern('^[0-9a-f]{32}$')][string]$EnsaioIpc,
    [ValidateSet('bilateral','normal','abrupto','timeout','falha','supervisor')][string]$CenarioIpc = 'normal',
    [switch]$SupervisorIpc,
    [switch]$AcompanharSupervisor,
    [string]$RaizDadosIpc
)

$ErrorActionPreference = 'Stop'
$faseSupervisor = 20
trap {
    if ($SupervisorIpc) { exit $faseSupervisor }
    throw $_
}
$identidade = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [Security.Principal.WindowsPrincipal]::new($identidade)
if ($identidade.Name -notmatch '^[^\\]+\\magika_(autoridade|executor)14$' -or
    $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or
    ($identidade.Groups | Where-Object Value -eq 'S-1-5-32-544')) {
    throw 'Use o console de uma identidade dedicada sem associação a Administradores.'
}

if ($EnsaioIpc) {
    $faseSupervisor = 23
    . (Join-Path $PSScriptRoot 'observar-processo-ipc-etapa14.ps1')
    $perfil = $identidade.Name.Split('\')[-1] -replace '^magika_|14$',''
    if (!$SupervisorIpc) {
        if ($RaizDadosIpc) { throw 'Raiz reservada ao supervisor.' }
        $RaizDadosIpc = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonApplicationData)
    }
    $privado = Get-TemporarioIpcEtapa14 $RaizDadosIpc $perfil
    $registro = Join-Path $privado "ipc-$EnsaioIpc.jsonl"
    if ($SupervisorIpc) {
        $faseSupervisor = 25
        if ($env:TEMP -ine $privado -or $env:TMP -ine $privado) { throw 'Diretorio temporario divergente.' }
        if ([IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') -ine $privado) { throw 'Temp efetivo divergente.' }
        $pasta = Get-Item -LiteralPath $privado -Force
        if (!$pasta.PSIsContainer -or ($pasta.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Temp privado invalido ou redirecionado.'
        }
        $prova = Join-Path $privado ("bootstrap-" + [guid]::NewGuid().ToString('N') + ".tmp")
        $teste = [IO.FileStream]::new($prova,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,
            [IO.FileShare]::None,4096,[IO.FileOptions]::DeleteOnClose)
        $teste.Dispose()
    }
}

$fonte = @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

public static partial class MagikaNodeProtegido_TIPO {
    [StructLayout(LayoutKind.Sequential)]
    struct SecurityAttributes {
        public int Length;
        public IntPtr Descriptor;
        public int InheritHandle;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct StartupInfo {
        public int Size;
        public IntPtr Reserved, Desktop, Title;
        public uint X, Y, XSize, YSize, XChars, YChars, Fill, Flags;
        public ushort Show, ReservedSize;
        public IntPtr ReservedData, Input, Output, Error;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct ProcessInformation {
        public IntPtr Process, Thread;
        public uint Pid, Tid;
    }

    [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern bool ConvertStringSecurityDescriptorToSecurityDescriptor(
        string sddl, uint revision, out IntPtr descriptor, IntPtr size);

    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern bool CreateProcessW(string application, StringBuilder command,
        ref SecurityAttributes process, ref SecurityAttributes thread, bool inheritHandles,
        uint flags, IntPtr environment, string directory, ref StartupInfo startup,
        out ProcessInformation result);

    [DllImport("kernel32.dll")]
    static extern IntPtr LocalFree(IntPtr memory);

    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll")]
    static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern uint ResumeThread(IntPtr thread);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool TerminateProcess(IntPtr process, uint exitCode);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);
    [DllImport("advapi32.dll", SetLastError=true)]
    static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
    [DllImport("advapi32.dll", SetLastError=true)]
    static extern bool GetTokenInformation(IntPtr token, int kind, IntPtr data, int size, out int needed);
    [DllImport("advapi32.dll", SetLastError=true)]
    static extern bool SetTokenInformation(IntPtr token, int kind, ref IntPtr data, int size);
    [DllImport("advapi32.dll", SetLastError=true)]
    static extern bool GetSecurityDescriptorDacl(IntPtr descriptor, out int present,
        out IntPtr acl, out int defaulted);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool SetHandleInformation(IntPtr handle, uint mask, uint flags);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool DuplicateHandle(IntPtr source, IntPtr handle, IntPtr target,
        out IntPtr duplicate, uint access, bool inherit, uint options);
    [DllImport("kernelbase.dll", ExactSpelling=true)]
    static extern bool CompareObjectHandles(IntPtr first, IntPtr second);

    static void VerifyNoInheritance(IntPtr process, IntPtr marker) {
        IntPtr duplicate;
        IntPtr current = GetCurrentProcess();
        const uint SameAccess = 2;
        if (!DuplicateHandle(current, marker, current, out duplicate, 0, false, SameAccess))
            throw new Win32Exception(Marshal.GetLastWin32Error());
        try {
            if (!CompareObjectHandles(marker, duplicate))
                throw new InvalidOperationException("Handle control failed.");
        } finally { CloseHandle(duplicate); }
        if (!DuplicateHandle(process, marker, current, out duplicate, 0, false, SameAccess)) {
            int error = Marshal.GetLastWin32Error();
            if (error == 6) return;
            throw new Win32Exception(error);
        }
        try {
            if (CompareObjectHandles(marker, duplicate))
                throw new InvalidOperationException("Unexpected inherited handle.");
        } finally { CloseHandle(duplicate); }
    }

    static byte[] TokenInfo(IntPtr token, int kind) {
        int size;
        if (GetTokenInformation(token, kind, IntPtr.Zero, 0, out size) ||
            Marshal.GetLastWin32Error() != 122) throw new Win32Exception(Marshal.GetLastWin32Error());
        IntPtr buffer = Marshal.AllocHGlobal(size);
        try {
            if (!GetTokenInformation(token, kind, buffer, size, out size))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            if (kind == 6) {
                IntPtr acl = Marshal.ReadIntPtr(buffer);
                if (acl == IntPtr.Zero) throw new InvalidOperationException("Null token DACL.");
                byte[] result = new byte[(ushort)Marshal.ReadInt16(acl, 2)];
                Marshal.Copy(acl, result, 0, result.Length);
                return result;
            }
            byte[] id = new byte[8];
            Marshal.Copy(buffer, id, 0, id.Length);
            return id;
        } finally { Marshal.FreeHGlobal(buffer); }
    }

    static void ProtectToken(IntPtr process, IntPtr descriptor) {
        IntPtr parent, child;
        const uint TokenQuery = 8, TokenAdjustDefault = 128;
        if (!OpenProcessToken(GetCurrentProcess(), TokenQuery, out parent))
            throw new Win32Exception(Marshal.GetLastWin32Error());
        try {
            if (!OpenProcessToken(process, TokenQuery | TokenAdjustDefault, out child))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            try {
                if (BitConverter.ToInt64(TokenInfo(parent, 10), 0) == BitConverter.ToInt64(TokenInfo(child, 10), 0))
                    throw new InvalidOperationException("Child token is not distinct.");
                IntPtr acl;
                int present, defaulted;
                if (!GetSecurityDescriptorDacl(descriptor, out present, out acl, out defaulted))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                if (present == 0 || acl == IntPtr.Zero) throw new InvalidOperationException("Missing DACL.");
                byte[] expected = new byte[(ushort)Marshal.ReadInt16(acl, 2)];
                Marshal.Copy(acl, expected, 0, expected.Length);
                if (!SetTokenInformation(child, 6, ref acl, IntPtr.Size))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                if (!System.Linq.Enumerable.SequenceEqual(expected, TokenInfo(child, 6)))
                    throw new InvalidOperationException("Child token DACL verification failed.");
            } finally { CloseHandle(child); }
        } finally { CloseHandle(parent); }
    }

    public sealed class Launch : IDisposable {
        readonly Microsoft.Win32.SafeHandles.SafeWaitHandle process;
        public uint Pid { get; private set; }
        public uint Tid { get; private set; }
        public string CreatedUtc { get; private set; }
        internal Launch(uint pid, uint tid, IntPtr handle, long created) {
            Pid = pid; Tid = tid;
            CreatedUtc = DateTime.FromFileTimeUtc(created).ToString("o");
            process = new Microsoft.Win32.SafeHandles.SafeWaitHandle(handle, true);
        }
        public uint? ExitCode() {
            IntPtr handle = process.DangerousGetHandle();
            uint wait = WaitForSingleObject(handle, 0);
            if (wait == 258) return null;
            if (wait != 0) throw new Win32Exception(Marshal.GetLastWin32Error());
            uint code;
            Check(GetExitCodeProcess(handle, out code));
            return code;
        }
        public bool Wait(int milliseconds) {
            uint result = WaitForSingleObject(process.DangerousGetHandle(), (uint)milliseconds);
            if (result == 258) return false;
            if (result != 0) throw new Win32Exception(Marshal.GetLastWin32Error());
            return true;
        }
        public uint Stop() {
            IntPtr handle = process.DangerousGetHandle();
            uint? code = ExitCode();
            if (code.HasValue) return code.Value;
            if (!TerminateProcess(handle, 26) && WaitForSingleObject(handle, 0) != 0)
                throw new Win32Exception(Marshal.GetLastWin32Error());
            if (WaitForSingleObject(handle, 5000) != 0) throw new TimeoutException();
            return ExitCode().Value;
        }
        public void Dispose() { process.Dispose(); }
    }

    public static uint[] Start(string node, string sid, string systemRoot, int seconds, bool withChild, bool stableThreads,
        string supervisor = null, string arguments = null, string temp = null) {
        using (var launch = StartTracked(node, sid, systemRoot, seconds, withChild, stableThreads, supervisor, arguments, temp))
            return new uint[] { launch.Pid, launch.Tid };
    }

    public static Launch StartTracked(string node, string sid, string systemRoot, int seconds, bool withChild, bool stableThreads,
        string supervisor = null, string arguments = null, string temp = null) {
        IntPtr descriptor;
        if (!ConvertStringSecurityDescriptorToSecurityDescriptor(
            "O:" + sid + "D:P(A;;GA;;;SY)(A;;GA;;;" + sid + ")", 1, out descriptor, IntPtr.Zero))
            throw new Win32Exception(Marshal.GetLastWin32Error());

        IntPtr environment = IntPtr.Zero;
        try {
            environment = Marshal.StringToHGlobalUni("SystemRoot=" + systemRoot + "\0" +
                (temp == null ? "" : "TEMP=" + temp + "\0TMP=" + temp + "\0"));
            SecurityAttributes process = new SecurityAttributes {
                Length = Marshal.SizeOf(typeof(SecurityAttributes)), Descriptor = descriptor
            };
            SecurityAttributes thread = process;
            StartupInfo startup = new StartupInfo { Size = Marshal.SizeOf(typeof(StartupInfo)) };
            string timer = "setTimeout(()=>{}," +
                (seconds * 1000).ToString(System.Globalization.CultureInfo.InvariantCulture) + ")";
            if (stableThreads) timer = "for(let i=0;i<4;i++){const w=new (require('node:worker_threads').Worker)" +
                "('setInterval(()=>{},1000)',{eval:true});w.unref()};" + timer;
            string childScript = BitConverter.ToString(Encoding.UTF8.GetBytes(timer)).Replace("-", "");
            string script = withChild
                ? "require('node:child_process').spawn(process.execPath,['--eval',\"eval(Buffer.from('" +
                  childScript + "','hex').toString())\"],{stdio:'ignore',windowsHide:true});" + timer : timer;
            string encoded = BitConverter.ToString(Encoding.UTF8.GetBytes(script)).Replace("-", "");
            var command = new StringBuilder("\"" + node + "\" --eval \"eval(Buffer.from('" + encoded +
                "','hex').toString())\"");
            if (supervisor != null) {
                node = supervisor;
                command = new StringBuilder("\"" + supervisor + "\" " + arguments);
            }
            ProcessInformation result;
            const uint CreateNoWindow = 0x08000000;
            const uint CreateUnicodeEnvironment = 0x00000400;
            const uint CreateSuspended = 4;
            using (var marker = new System.Threading.EventWaitHandle(false, System.Threading.EventResetMode.ManualReset)) {
            IntPtr markerHandle = marker.SafeWaitHandle.DangerousGetHandle();
            if (!SetHandleInformation(markerHandle, 1, 1))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            if (!CreateProcessW(node, command, ref process, ref thread, false,
                CreateNoWindow | CreateUnicodeEnvironment | CreateSuspended, environment,
                System.IO.Path.Combine(systemRoot, "System32"), ref startup, out result))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            bool transferred = false;
            try {
                VerifyNoInheritance(result.Process, markerHandle);
                ProtectToken(result.Process, descriptor);
                long created, exited, kernel, user;
                Check(GetProcessTimes(result.Process, out created, out exited, out kernel, out user));
                uint previous = ResumeThread(result.Thread);
                if (previous == UInt32.MaxValue) throw new Win32Exception(Marshal.GetLastWin32Error());
                if (previous != 1) throw new InvalidOperationException("Unexpected thread suspension count.");
                var launch = new Launch(result.Pid, result.Tid, result.Process, created);
                transferred = true;
                return launch;
            } catch (Exception launchError) {
                if (!TerminateProcess(result.Process, 1) && WaitForSingleObject(result.Process, 0) != 0)
                    throw new InvalidOperationException("Cannot terminate failed launch.", launchError);
                if (WaitForSingleObject(result.Process, 5000) != 0)
                    throw new InvalidOperationException("Cannot confirm failed launch exited.", launchError);
                throw;
            }
            finally { CloseHandle(result.Thread); if (!transferred) CloseHandle(result.Process); }
            }
        } finally {
            if (environment != IntPtr.Zero) Marshal.FreeHGlobal(environment);
            LocalFree(descriptor);
        }
    }
}
'@
$faseSupervisor = 21
$fonte += [Environment]::NewLine + [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'ipc-protegido-etapa14.cs'))
$sha = [Security.Cryptography.SHA256]::Create()
try { $hash = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($fonte))).Replace('-', '') }
finally { $sha.Dispose() }
$nomeTipo = "MagikaNodeProtegido_$hash"
$tipo = $nomeTipo -as [type]
$faseSupervisor = 22
if (!$tipo) {
    Add-Type -TypeDefinition ($fonte.Replace('MagikaNodeProtegido_TIPO', $nomeTipo))
    $tipo = $nomeTipo -as [type]
}

$faseSupervisor = 23
$node = 'C:\Program Files\nodejs\node.exe'
if ($UsarExecutavelInexistente) { $node = Join-Path (Split-Path $node) ([guid]::NewGuid().ToString() + '.exe') }
$systemRoot = Split-Path ([Environment]::SystemDirectory)
if ($EnsaioIpc) {
    if ($SupervisorIpc) {
        if ($CenarioIpc -eq 'falha') { $node = Join-Path (Split-Path $node) ([guid]::NewGuid().ToString() + '.exe') }
        $faseSupervisor = 24
        $tipo::RunIpc($node, $identidade.User.Value, $systemRoot,
            (Join-Path $PSScriptRoot 'ensaiar-ipc-etapa14.mjs'), $registro, $EnsaioIpc, $CenarioIpc)
    } else {
        if (Test-Path -LiteralPath $registro) { throw 'Use um identificador novo.' }
        $ps = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
        $politica = (Get-ExecutionPolicy).ToString()
        $argumentos = Get-ArgumentosSupervisorIpcEtapa14 $PSCommandPath "-EnsaioIpc $EnsaioIpc -CenarioIpc $CenarioIpc -SupervisorIpc -RaizDadosIpc `"$RaizDadosIpc`""
        $lancamento = $tipo::StartTracked($node, $identidade.User.Value, $systemRoot, 5, $false, $false, $ps, $argumentos,
            (Split-Path -Parent $registro))
        $info = [pscustomobject]@{ Ensaio=$EnsaioIpc; SID=$identidade.User.Value; SupervisorPID=$lancamento.Pid
            SupervisorCriadoUtc=$lancamento.CreatedUtc; Registro=$registro; PoliticaSolicitada=$politica; Controle=$null }
        if ($AcompanharSupervisor) { $info.Controle = $lancamento } else { $lancamento.Dispose() }
        $info
    }
    return
}
if ($SupervisorIpc) { throw 'Informe o identificador do ensaio IPC.' }
$ids = $tipo::Start($node, $identidade.User.Value, $systemRoot, $DuracaoSegundos, $ComFilhoInerte.IsPresent, $ThreadsEstaveis.IsPresent)
$processo = Get-CimInstance Win32_Process -Filter "ProcessId=$($ids[0])"
if (!$processo) { throw 'Node exited before process verification.' }
$dono = Invoke-CimMethod -InputObject $processo -MethodName GetOwnerSid
if ($dono.ReturnValue -ne 0 -or $dono.Sid -ne $identidade.User.Value -or
    $processo.Name -ne 'node.exe' -or $processo.ParentProcessId -ne $PID) {
    throw 'Unexpected process identity.'
}
$filho = $null
if ($ComFilhoInerte) {
    $limite = [Diagnostics.Stopwatch]::StartNew()
    do {
        $filho = @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$($ids[0]) AND Name='node.exe'")
        if (!$filho.Count) { Start-Sleep -Milliseconds 100 }
    } until ($filho.Count -or $limite.ElapsedMilliseconds -ge 2500)
    if ($filho.Count -ne 1) { throw 'Descendente inerte ausente ou ambíguo.' }
    $sidFilho = Invoke-CimMethod -InputObject $filho[0] -MethodName GetOwnerSid
    if ($sidFilho.ReturnValue -ne 0 -or $sidFilho.Sid -ne $dono.Sid) {
        throw 'SID inesperado no descendente inerte.'
    }
    $filho = [pscustomobject]@{
        PID = $filho[0].ProcessId
        CriadoUtc = $filho[0].CreationDate.ToUniversalTime().ToString('o')
    }
}
[pscustomobject]@{
    PID = $ids[0]
    TID = $ids[1]
    SID = $dono.Sid
    CriadoUtc = $processo.CreationDate.ToUniversalTime().ToString('o')
    DuracaoSegundos = $DuracaoSegundos
    HerancaMarcador = 'Ausente'
    Filho = $filho
} | ConvertTo-Json -Compress
