using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class MagikaThreadsV1 {
    public sealed class ThreadInfo {
        public uint TID { get; set; }
        public string Criacao { get; set; }
    }

    [DllImport("ntdll.dll")]
    static extern int NtQuerySystemInformation(int info, IntPtr buffer, int size, out int needed);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern IntPtr OpenThread(uint access, bool inherit, uint tid);
    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr handle);

    public static int Sondar(uint tid, uint access) {
        IntPtr handle = OpenThread(access, false, tid);
        if (handle == IntPtr.Zero) return Marshal.GetLastWin32Error();
        CloseHandle(handle);
        return 0;
    }

    // Layout of SystemProcessInformation and its thread records on Windows x64.
    // Reject unfamiliar layouts rather than returning partial coverage.
    public static ThreadInfo[] Enumerar(uint pid) {
        if (IntPtr.Size != 8 ||
            Environment.GetEnvironmentVariable("PROCESSOR_ARCHITECTURE") != "AMD64")
            throw new PlatformNotSupportedException("Windows x64 required.");
        const int processHeader = 256, threadSize = 80;
        for (int capacity = 1024 * 1024; capacity <= 64 * 1024 * 1024; capacity *= 2) {
            IntPtr buffer = Marshal.AllocHGlobal(capacity);
            try {
                int actual;
                int status = NtQuerySystemInformation(5, buffer, capacity, out actual);
                if (status == unchecked((int)0xC0000004)) continue;
                if (status != 0 || actual <= 0 || actual > capacity)
                    throw new InvalidOperationException("Snapshot NTSTATUS 0x" + status.ToString("X8"));
                for (int offset = 0; offset <= actual - processHeader;) {
                    IntPtr process = IntPtr.Add(buffer, offset);
                    int next = Marshal.ReadInt32(process);
                    int length = next == 0 ? actual - offset : next;
                    int count = Marshal.ReadInt32(process, 4);
                    if (length < processHeader || length > actual - offset || count < 0 ||
                        count > (length - processHeader) / threadSize)
                        throw new InvalidOperationException("Unexpected snapshot layout.");
                    if (Marshal.ReadInt64(process, 80) == pid) {
                        var rows = new List<ThreadInfo>(count);
                        var ids = new HashSet<uint>();
                        for (int i = 0; i < count; i++) {
                            IntPtr thread = IntPtr.Add(process, processHeader + i * threadSize);
                            long time = Marshal.ReadInt64(thread, 16);
                            long tid = Marshal.ReadInt64(thread, 48);
                            if (Marshal.ReadInt64(thread, 40) != pid || time <= 0 || tid <= 0 ||
                                tid > UInt32.MaxValue || !ids.Add((uint)tid))
                                throw new InvalidOperationException("Unexpected thread identity.");
                            rows.Add(new ThreadInfo { TID = (uint)tid, Criacao = DateTime.FromFileTimeUtc(time).ToString("o") });
                        }
                        return rows.ToArray();
                    }
                    if (next == 0) break;
                    offset += next;
                }
                throw new InvalidOperationException("Target process missing from snapshot.");
            } finally { Marshal.FreeHGlobal(buffer); }
        }
        throw new InvalidOperationException("Snapshot exceeds capacity.");
    }
}
