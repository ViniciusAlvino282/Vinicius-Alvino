public static partial class MagikaNodeProtegido_TIPO {
    [StructLayout(LayoutKind.Sequential)]
    struct StartupInfoEx { public StartupInfo Startup; public IntPtr Attributes; }

    [StructLayout(LayoutKind.Sequential)]
    struct JobLimits {
        public long ProcessTime, JobTime;
        public uint Flags;
        public UIntPtr MinWorkingSet, MaxWorkingSet;
        public uint ActiveProcesses;
        public UIntPtr Affinity;
        public uint Priority, Scheduling;
        public ulong ReadOps, WriteOps, OtherOps, ReadBytes, WriteBytes, OtherBytes;
        public UIntPtr ProcessMemory, JobMemory, PeakProcess, PeakJob;
    }

    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool CreatePipe(out IntPtr read, out IntPtr write, ref SecurityAttributes sa, uint size);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool InitializeProcThreadAttributeList(IntPtr list, int count, int flags, ref IntPtr size);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool UpdateProcThreadAttribute(IntPtr list, uint flags, IntPtr key, IntPtr value,
        IntPtr size, IntPtr previous, IntPtr returned);
    [DllImport("kernel32.dll")]
    static extern void DeleteProcThreadAttributeList(IntPtr list);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern bool CreateProcessW(string application, StringBuilder command, ref SecurityAttributes process,
        ref SecurityAttributes thread, bool inheritHandles, uint flags, IntPtr environment,
        string directory, ref StartupInfoEx startup, out ProcessInformation result);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern IntPtr CreateJobObject(ref SecurityAttributes sa, string name);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool SetInformationJobObject(IntPtr job, int kind, ref JobLimits limits, int size);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool IsProcessInJob(IntPtr process, IntPtr job, out bool assigned);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool GetExitCodeProcess(IntPtr process, out uint code);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool GetProcessTimes(IntPtr process, out long created, out long exited, out long kernel, out long user);
    [DllImport("advapi32.dll", SetLastError=true)]
    static extern bool GetKernelObjectSecurity(IntPtr handle, uint info, byte[] data, uint size, out uint needed);
    [DllImport("ntdll.dll")]
    static extern int NtQueryInformationProcess(IntPtr process, int kind, IntPtr data, int size, out int needed);

    sealed class UnexpectedInheritance : Exception { }
    sealed class UnexpectedAuthentication : Exception { }

    static void Check(bool ok) {
        if (!ok) throw new Win32Exception(Marshal.GetLastWin32Error());
    }

    static void VerifyDescriptor(IntPtr handle, string sid) {
        uint size;
        if (GetKernelObjectSecurity(handle, 5, null, 0, out size) ||
            Marshal.GetLastWin32Error() != 122) throw new InvalidOperationException("Descriptor size");
        byte[] data = new byte[size];
        Check(GetKernelObjectSecurity(handle, 5, data, size, out size));
        var actual = new System.Security.AccessControl.RawSecurityDescriptor(data, 0);
        var expected = new System.Security.AccessControl.RawSecurityDescriptor(
            "O:" + sid + "D:P(A;;GA;;;SY)(A;;GA;;;" + sid + ")");
        if (actual.Owner == null || actual.Owner.Value != sid || actual.DiscretionaryAcl == null ||
            (actual.ControlFlags & System.Security.AccessControl.ControlFlags.DiscretionaryAclProtected) == 0 ||
            actual.DiscretionaryAcl.Count != 2) throw new InvalidOperationException("Unexpected object DACL");
        for (int i = 0; i < 2; i++) {
            var ace = actual.DiscretionaryAcl[i] as System.Security.AccessControl.CommonAce;
            var allowed = (System.Security.AccessControl.CommonAce)expected.DiscretionaryAcl[i];
            if (ace == null || ace.AceType != allowed.AceType || ace.AceFlags != allowed.AceFlags ||
                ace.SecurityIdentifier.Value != allowed.SecurityIdentifier.Value ||
                (ace.AccessMask != allowed.AccessMask && ace.AccessMask != 0x001f01ff &&
                 ace.AccessMask != 0x001f0fff && ace.AccessMask != 0x001fffff))
                throw new InvalidOperationException("Unexpected object ACE");
        }
    }

    static void VerifyTokenDacl(string sid) {
        IntPtr token;
        Check(OpenProcessToken(GetCurrentProcess(), 8, out token));
        try {
            var acl = new System.Security.AccessControl.RawAcl(TokenInfo(token, 6), 0);
            var expected = new System.Security.AccessControl.RawSecurityDescriptor(
                "D:(A;;GA;;;SY)(A;;GA;;;" + sid + ")").DiscretionaryAcl;
            byte[] a = new byte[acl.BinaryLength], b = new byte[expected.BinaryLength];
            acl.GetBinaryForm(a, 0);
            expected.GetBinaryForm(b, 0);
            if (!System.Linq.Enumerable.SequenceEqual(a, b)) throw new InvalidOperationException("Supervisor token DACL");
        } finally { CloseHandle(token); }
    }

    static string Identity(IntPtr process, uint pid, string prefix) {
        long created, exited, kernel, user;
        Check(GetProcessTimes(process, out created, out exited, out kernel, out user));
        return ",\"" + prefix + "PID\":" + pid + ",\"" + prefix + "CriadoUtc\":\"" +
            DateTime.FromFileTimeUtc(created).ToString("o") + "\"";
    }

    static void VerifySelected(IntPtr process, IntPtr handle) {
        IntPtr copy;
        Check(DuplicateHandle(process, handle, GetCurrentProcess(), out copy, 0, false, 2));
        try {
            if (!CompareObjectHandles(copy, handle)) throw new InvalidOperationException("Wrong inherited object");
        } finally { CloseHandle(copy); }
    }

    static System.Collections.Generic.Dictionary<IntPtr, long> HandleSnapshot(IntPtr process) {
        if (IntPtr.Size != 8) throw new PlatformNotSupportedException("Windows x64 required");
        IntPtr table = IntPtr.Zero;
        try {
            int size = 4096;
            int status, needed;
            do {
                if (table != IntPtr.Zero) Marshal.FreeHGlobal(table);
                table = Marshal.AllocHGlobal(size);
                status = NtQueryInformationProcess(process, 51, table, size, out needed);
                if (status == 0) break;
                if (status != unchecked((int)0xc0000004) || needed <= size || needed > 1048576)
                    throw new InvalidOperationException("Descendant handle snapshot unavailable");
                size = needed;
            } while (true);
            long count = Marshal.ReadInt64(table);
            const int headerSize = 16, entrySize = 40;
            if (count <= 0 || count > (size - headerSize) / entrySize)
                throw new InvalidOperationException("Invalid descendant handle snapshot");
            var handles = new System.Collections.Generic.Dictionary<IntPtr, long>();
            for (int i = 0; i < count; i++) {
                int entry = headerSize + i * entrySize;
                // GrantedAccess and ObjectTypeIndex are adjacent 32-bit fields.
                handles.Add(Marshal.ReadIntPtr(table, entry), Marshal.ReadInt64(table, entry + 24));
            }
            return handles;
        } finally { if (table != IntPtr.Zero) Marshal.FreeHGlobal(table); }
    }

    static int VerifyDescendant(IntPtr process, IntPtr target, IntPtr[] selected) {
        var originals = new IntPtr[selected.Length];
        try {
            var targetHandles = HandleSnapshot(target);
            var typesAndRights = new System.Collections.Generic.HashSet<long>();
            for (int i = 0; i < selected.Length; i++) {
                typesAndRights.Add(targetHandles[selected[i]]);
                Check(DuplicateHandle(target, selected[i], GetCurrentProcess(), out originals[i], 0, false, 2));
            }
            var descendantHandles = HandleSnapshot(process);
            foreach (var entry in descendantHandles) {
                // Inheritance preserves the object type and the granted access mask.
                if (!typesAndRights.Contains(entry.Value)) continue;
                IntPtr copy;
                Check(DuplicateHandle(process, entry.Key, GetCurrentProcess(), out copy, 0, false, 2));
                try {
                    foreach (IntPtr original in originals)
                        if (CompareObjectHandles(copy, original)) throw new UnexpectedInheritance();
                } finally { CloseHandle(copy); }
            }
            return descendantHandles.Count;
        } finally {
            foreach (IntPtr handle in originals) if (handle != IntPtr.Zero) CloseHandle(handle);
        }
    }

    static System.IO.FileStream PipeStream(ref IntPtr handle, System.IO.FileAccess access) {
        var safe = new Microsoft.Win32.SafeHandles.SafeFileHandle(handle, true);
        handle = IntPtr.Zero;
        try { return new System.IO.FileStream(safe, access, 4096, false); }
        catch { safe.Dispose(); throw; }
    }

    static int Request(int port, string path, string bearer, string expected) {
        var request = (System.Net.HttpWebRequest)System.Net.WebRequest.Create("http://127.0.0.1:" + port + path);
        request.Proxy = null;
        request.AllowAutoRedirect = false;
        request.KeepAlive = false;
        request.Method = "POST";
        request.ContentLength = 0;
        request.Timeout = request.ReadWriteTimeout = 3000;
        if (bearer != null) request.Headers["Authorization"] = "Bearer " + bearer;
        try {
            using (var response = (System.Net.HttpWebResponse)request.GetResponse())
            using (var reader = new System.IO.StreamReader(response.GetResponseStream())) {
                if (expected != null && reader.ReadToEnd() != expected) throw new InvalidOperationException("Unexpected HTTP response");
                return (int)response.StatusCode;
            }
        } catch (System.Net.WebException error) {
            if (error.Response == null) throw;
            using (var response = (System.Net.HttpWebResponse)error.Response)
                return (int)response.StatusCode;
        }
    }

    static string RandomMarker() {
        byte[] bytes = new byte[32];
        using (var rng = System.Security.Cryptography.RandomNumberGenerator.Create()) rng.GetBytes(bytes);
        return BitConverter.ToString(bytes).Replace("-", "").ToLowerInvariant();
    }

    public static void RunIpc(string node, string sid, string root, string script,
        string record, string trial, string scenario) {
        using (var stream = new System.IO.FileStream(record, System.IO.FileMode.CreateNew,
            System.IO.FileAccess.Write, System.IO.FileShare.Read))
        using (var log = new System.IO.StreamWriter(stream)) {
            log.AutoFlush = true;
            Action<string,string> emit = (eventName, fields) => log.WriteLine(
                "{\"ensaio\":\"" + trial + "\",\"sid\":\"" + sid + "\",\"cenario\":\"" + scenario +
                "\",\"utc\":\"" + DateTime.UtcNow.ToString("o") + "\",\"evento\":\"" + eventName + "\"" + fields + "}");
            string stage = "supervisor";
            string identities = "";
            string terminal = null;
            var handles = new IntPtr[6];
            IntPtr descriptor = IntPtr.Zero, env = IntPtr.Zero, list = IntPtr.Zero, values = IntPtr.Zero, job = IntPtr.Zero;
            bool listReady = false;
            ProcessInformation child = new ProcessInformation();
            System.IO.FileStream input = null, output = null, errors = null;
            try {
                VerifyDescriptor(GetCurrentProcess(), sid);
                VerifyTokenDacl(sid);
                string supervisor;
                using (var current = System.Diagnostics.Process.GetCurrentProcess())
                    supervisor = Identity(GetCurrentProcess(), (uint)current.Id, "supervisor");
                stage = "endpoints";
                Check(ConvertStringSecurityDescriptorToSecurityDescriptor(
                    "O:" + sid + "D:P(A;;GA;;;SY)(A;;GA;;;" + sid + ")", 1, out descriptor, IntPtr.Zero));
                var sa = new SecurityAttributes { Length = Marshal.SizeOf(typeof(SecurityAttributes)), Descriptor = descriptor };
                job = CreateJobObject(ref sa, null);
                Check(job != IntPtr.Zero);
                var limits = new JobLimits { Flags = 0x2000 };
                Check(SetInformationJobObject(job, 9, ref limits, Marshal.SizeOf(typeof(JobLimits))));
                for (int i = 0; i < 6; i += 2) Check(CreatePipe(out handles[i], out handles[i + 1], ref sa, 4096));
                var selected = new[] { handles[0], handles[3], handles[5] };
                foreach (IntPtr handle in handles) VerifyDescriptor(handle, sid);
                foreach (IntPtr handle in selected) Check(SetHandleInformation(handle, 1, 1));
                var startup = new StartupInfoEx {
                    Startup = new StartupInfo { Size = Marshal.SizeOf(typeof(StartupInfoEx)), Flags = 0x100,
                        Input = selected[0], Output = selected[1], Error = selected[2] }
                };
                IntPtr bytes = IntPtr.Zero;
                if (InitializeProcThreadAttributeList(IntPtr.Zero, 2, 0, ref bytes) ||
                    Marshal.GetLastWin32Error() != 122) throw new InvalidOperationException("Attribute list size");
                list = Marshal.AllocHGlobal(bytes);
                Check(InitializeProcThreadAttributeList(list, 2, 0, ref bytes));
                listReady = true;
                values = Marshal.AllocHGlobal(4 * IntPtr.Size);
                Marshal.Copy(selected, 0, values, 3);
                Check(UpdateProcThreadAttribute(list, 0, new IntPtr(0x20002), values,
                    new IntPtr(3 * IntPtr.Size), IntPtr.Zero, IntPtr.Zero));
                IntPtr jobValue = IntPtr.Add(values, 3 * IntPtr.Size);
                Marshal.WriteIntPtr(jobValue, job);
                Check(UpdateProcThreadAttribute(list, 0, new IntPtr(0x2000d), jobValue,
                    new IntPtr(IntPtr.Size), IntPtr.Zero, IntPtr.Zero));
                startup.Attributes = list;
                env = Marshal.StringToHGlobalUni("SystemRoot=" + root + "\0");
                stage = "criacao";
                using (var sentinel = new System.Threading.EventWaitHandle(false, System.Threading.EventResetMode.ManualReset)) {
                    IntPtr marker = sentinel.SafeWaitHandle.DangerousGetHandle();
                    Check(SetHandleInformation(marker, 1, 1));
                    var thread = sa;
                    var command = new StringBuilder("\"" + node + "\" \"" + script + "\" protegido");
                    if (!CreateProcessW(node, command, ref sa, ref thread, true, 0x08080404,
                        env, System.IO.Path.Combine(root, "System32"), ref startup, out child)) {
                        int win32 = Marshal.GetLastWin32Error();
                        if (scenario == "falha" && win32 == 2) {
                            Check(CloseHandle(job));
                            job = IntPtr.Zero;
                            terminal = supervisor + ",\"win32\":2,\"destinatarioCriado\":false,\"jobFechado\":true";
                            return;
                        }
                        throw new Win32Exception(win32);
                    }
                    stage = "preRetomada";
                    bool assigned;
                    Check(IsProcessInJob(child.Process, job, out assigned));
                    if (!assigned) throw new InvalidOperationException("Process not in expected job");
                    VerifyDescriptor(child.Process, sid);
                    VerifyDescriptor(child.Thread, sid);
                    VerifyNoInheritance(child.Process, marker);
                    foreach (IntPtr handle in selected) VerifySelected(child.Process, handle);
                    foreach (int index in new[] { 0, 3, 5 }) {
                        Check(CloseHandle(handles[index]));
                        handles[index] = IntPtr.Zero;
                    }
                    ProtectToken(child.Process, descriptor);
                    if (ResumeThread(child.Thread) != 1) throw new InvalidOperationException("Resume failed");
                }
                input = PipeStream(ref handles[1], System.IO.FileAccess.Write);
                output = PipeStream(ref handles[2], System.IO.FileAccess.Read);
                errors = PipeStream(ref handles[4], System.IO.FileAccess.Read);
                var stderr = System.Threading.Tasks.Task.Factory.StartNew(() => errors.ReadByte());
                var stdout = new System.IO.StreamReader(output);
                string target = Identity(child.Process, child.Pid, "destinatario");
                string token = RandomMarker();
                string exec = Guid.NewGuid().ToString(), id = Guid.NewGuid().ToString();
                long expiry = (long)(DateTime.UtcNow - new DateTime(1970, 1, 1)).TotalMilliseconds + 90000;
                string configuration = "{\"token\":\"" + token + "\",\"execucaoId\":\"" + exec +
                    "\",\"titularId\":\"" + id + "\",\"expiraEm\":" + expiry.ToString(System.Globalization.CultureInfo.InvariantCulture) + "}\n";
                byte[] message = Encoding.UTF8.GetBytes(configuration);
                stage = "protocolo";
                if (scenario != "timeout") {
                    input.Write(message, 0, message.Length);
                    input.Flush();
                }
                Array.Clear(message, 0, message.Length);
                var ready = System.Threading.Tasks.Task.Factory.StartNew(() => stdout.ReadLine());
                if (!ready.Wait(5000)) {
                    if (scenario != "timeout") throw new TimeoutException();
                    Check(TerminateProcess(child.Process, 1));
                    if (WaitForSingleObject(child.Process, 5000) != 0) throw new TimeoutException();
                    Check(CloseHandle(job));
                    job = IntPtr.Zero;
                    uint timeoutExit;
                    Check(GetExitCodeProcess(child.Process, out timeoutExit));
                    if (timeoutExit != 1 || !ready.Wait(3000) || ready.Result != null ||
                        !stderr.Wait(3000) || stderr.Result != -1)
                        throw new InvalidOperationException("Unexpected timeout output");
                    terminal = supervisor + target + ",\"timeout\":true,\"saida\":1,\"destinatarioEncerrado\":true," +
                        "\"semProntidao\":true,\"jobFechado\":true";
                    return;
                }
                var publicData = (ready.Result ?? "").Split(' ');
                int port;
                uint descendant;
                if (publicData.Length != 2 || !int.TryParse(publicData[0], out port) || port < 1 || port > 65535 ||
                    !uint.TryParse(publicData[1], out descendant) || descendant == 0)
                    throw new InvalidOperationException("Unexpected ready frame");
                IntPtr grandchild = OpenProcess(0x100440, false, descendant);
                Check(grandchild != IntPtr.Zero);
                try {
                    identities = supervisor + target + Identity(grandchild, descendant, "descendente");
                    int descendantHandles = VerifyDescendant(grandchild, child.Process, selected);
                    string path = "/" + exec + "/criar/" + id;
                    int authorized = Request(port, path, token, "{\"id\":\"" + id + "\"}");
                    int missing = Request(port, path, null, null);
                    int invalid = Request(port, path, RandomMarker(), null);
                    if ((missing >= 200 && missing < 300) || (invalid >= 200 && invalid < 300))
                        throw new UnexpectedAuthentication();
                    if (authorized != 200 || missing != 401 || invalid != 401)
                        throw new InvalidOperationException("Unexpected HTTP status");
                    emit("pronto", identities + ",\"porta\":" + port + ",\"rotaSonda\":\"" + path + "\"" +
                        ",\"selecionados\":3,\"endpointsVerificados\":6,\"sentinelaAusente\":true,\"handlesDescendente\":" + descendantHandles +
                        ",\"http\":[200,401,401]");
                    stage = "encerramento";
                    if (scenario == "supervisor" || scenario == "bilateral") System.Threading.Thread.Sleep(45000);
                    if (scenario == "abrupto") Check(TerminateProcess(child.Process, 1));
                    input.Dispose();
                    input = null;
                    if (WaitForSingleObject(child.Process, 5000) != 0) throw new TimeoutException();
                    Check(CloseHandle(job));
                    job = IntPtr.Zero;
                    if (WaitForSingleObject(grandchild, 5000) != 0) throw new TimeoutException();
                    uint exit;
                    Check(GetExitCodeProcess(child.Process, out exit));
                    var stdoutEnd = System.Threading.Tasks.Task.Factory.StartNew(() => stdout.Read());
                    if (exit != (scenario == "abrupto" ? 1U : 0U) ||
                        !stderr.Wait(3000) || stderr.Result != -1 || !stdoutEnd.Wait(3000) || stdoutEnd.Result != -1)
                        throw new InvalidOperationException("Unexpected exit or output");
                    using (var socket = new System.Net.Sockets.TcpClient()) {
                        try {
                            socket.Connect(System.Net.IPAddress.Loopback, port);
                            throw new InvalidOperationException("Listener still active");
                        } catch (System.Net.Sockets.SocketException error) {
                            if (error.SocketErrorCode != System.Net.Sockets.SocketError.ConnectionRefused) throw;
                        }
                    }
                    terminal = identities + ",\"saida\":" + exit +
                        ",\"destinatarioEncerrado\":true,\"descendenteEncerrado\":true,\"jobFechado\":true," +
                        "\"portaLiberada\":true";
                } finally { CloseHandle(grandchild); }
            } catch (Exception error) {
                var native = error as Win32Exception;
                string violation = error is UnexpectedInheritance ? "herancaDireta" :
                    error is UnexpectedAuthentication ? "httpSemAutenticacao" : null;
                string result = violation == null ? "Inconclusivo" : "Reprovado";
                emit("falha", identities + ",\"fase\":\"" + stage + "\"" +
                    (violation == null ? "" : ",\"violacao\":\"" + violation + "\"") +
                    (native == null ? "" : ",\"win32\":" + native.NativeErrorCode) + ",\"classificacao\":\"" + result + "\"");
                throw new InvalidOperationException("Protected IPC probe failed at " + stage);
            } finally {
                bool released = true;
                if (job != IntPtr.Zero) released &= CloseHandle(job);
                if (child.Process != IntPtr.Zero) {
                    if (WaitForSingleObject(child.Process, 0) != 0) TerminateProcess(child.Process, 1);
                    released &= WaitForSingleObject(child.Process, 5000) == 0;
                    released &= CloseHandle(child.Thread);
                    released &= CloseHandle(child.Process);
                }
                if (input != null) input.Dispose();
                if (output != null) output.Dispose();
                if (errors != null) errors.Dispose();
                foreach (IntPtr handle in handles) if (handle != IntPtr.Zero) released &= CloseHandle(handle);
                if (listReady) DeleteProcThreadAttributeList(list);
                foreach (IntPtr memory in new[] { list, values, env }) if (memory != IntPtr.Zero) Marshal.FreeHGlobal(memory);
                if (descriptor != IntPtr.Zero) LocalFree(descriptor);
                if (terminal != null)
                    emit(released ? "limpo" : "falha", terminal + ",\"recursosFechados\":" +
                        (released ? "true" : "false") + ",\"classificacao\":\"Inconclusivo\"");
            }
        }
    }
}
