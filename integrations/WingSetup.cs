// One short-lived, interactive installation elevation. Runs only our two
// hash-pinned payloads, through their documented fixed maintenance commands.
// Argus owns its launch probe, recovery journal and Windows registration.
using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using System.Security.Principal;
using Microsoft.Win32;

[assembly: AssemblyTitle("Achmage Wing Setup")]
[assembly: AssemblyDescription("Achmage Wing maintenance and Argus Task Manager setup")]
[assembly: AssemblyProduct("Achmage Wing")]
[assembly: AssemblyVersion("@VERSION@.0")]

internal static class WingSetup {
    const string KeeperHash = "@KEEPER_SHA256@";
    const string ArgusHash = "@ARGUS_SHA256@";
    const string Receipt = @"SOFTWARE\Achmage\WingIntegrations";
    const string ServiceOwner = "ArgusServiceOwner";
    const string RouteOwner = "TaskManagerOwner";
    const string TaskKey = @"SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\taskmgr.exe";
    static readonly string Programs = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
    static readonly string Protected = Path.Combine(Programs, "Argus Privileged");
    static readonly string Launcher = "\"" + Path.Combine(Protected, "argus-taskmgr-launcher.exe") + "\" --task-manager";
    static readonly string Root = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);

    static string Read(string path, string name) {
        using (RegistryKey key = Registry.LocalMachine.OpenSubKey(path))
            return key == null ? "" : (key.GetValue(name, "", RegistryValueOptions.DoNotExpandEnvironmentNames) as string ?? "");
    }
    static bool HasService(string service) {
        using (RegistryKey k = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Services\" + service))
            return k != null;
    }
    static bool Same(string left, string right) {
        return String.Equals(left, right, StringComparison.OrdinalIgnoreCase);
    }
    static string Digest(Stream content) {
        using (SHA256 sha = SHA256.Create())
            return BitConverter.ToString(sha.ComputeHash(content)).Replace("-", "");
    }
    static bool Matches(string file, string hash) {
        if (!File.Exists(file)) return false;
        using (var f = File.OpenRead(file)) return Same(Digest(f), hash);
    }
    static string Stage(string folder, string relative, string hash) {
        string path = Path.Combine(folder, Path.GetFileName(relative));
        using (var source = File.OpenRead(Path.Combine(Root, relative))) {
            if (!Same(Digest(source), hash)) throw new InvalidDataException();
            source.Position = 0;
            using (var dest = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                source.CopyTo(dest);
        }
        if (!Matches(path, hash)) throw new InvalidDataException();
        return path;
    }
    static void Run(string path, string args) {
        var info = new ProcessStartInfo(path, args) {
            UseShellExecute = false, WorkingDirectory = Path.GetDirectoryName(path),
            CreateNoWindow = true, WindowStyle = ProcessWindowStyle.Hidden
        };
        using (Process p = Process.Start(info)) {
            if (p == null || !p.WaitForExit(120000) || p.ExitCode != 0) throw new InvalidOperationException();
        }
    }
    static void Save(string name, string sid) {
        using (var key = Registry.LocalMachine.CreateSubKey(Receipt)) {
            if (sid == null) key.DeleteValue(name, false);
            else key.SetValue(name, sid, RegistryValueKind.String);
        }
    }
    // This account can only relinquish what this installation acquired.
    static void Restore(string exe, string sid) {
        bool route = Read(Receipt, RouteOwner) == sid;
        bool service = Read(Receipt, ServiceOwner) == sid;
        if (!route && !service) return;
        if (HasService("ArgusPrivileged") && File.ReadAllText(Path.Combine(Protected, "owner.sid")).Trim() != sid)
            throw new UnauthorizedAccessException();
        if (route) {
            Run(exe, "--argus-taskmgr-manage restore " + sid);
            if (Same(Read(TaskKey, "Debugger"), Launcher)) throw new InvalidOperationException();
            Save(RouteOwner, null);
        }
        if (service) {
            // An independently enabled Argus route must retain its service.
            if (!route && Same(Read(TaskKey, "Debugger"), Launcher)) throw new InvalidOperationException();
            Run(exe, "--argus-service-manage uninstall " + sid);
            Save(ServiceOwner, null);
        }
    }
    static int Enable(string exe, string sid, int pid, long born) {
        string prior = Read(TaskKey, "Debugger");
        string installedBy = Read(Receipt, ServiceOwner), enabledBy = Read(Receipt, RouteOwner);
        if ((installedBy != "" && installedBy != sid) || (enabledBy != "" && enabledBy != sid)) return 21;
        if (prior != "" && !Same(prior, Launcher)) return 22;
        if (Same(prior, Launcher) && enabledBy != sid) return 0; // independent Argus
        bool fresh = !HasService("ArgusPrivileged");
        if (fresh) {
            Run(exe, "--argus-service-manage install " + sid);
            Save(ServiceOwner, sid);
        }
        try {
            if (File.ReadAllText(Path.Combine(Protected, "owner.sid")).Trim() != sid)
                throw new UnauthorizedAccessException();
            if (!Matches(Path.Combine(Protected, "argus-service.exe"), ArgusHash)) {
                if (Read(Receipt, ServiceOwner) != sid) return 23;
                Run(exe, "--argus-service-manage update " + sid);
            }
            if (!Same(Read(TaskKey, "Debugger"), Launcher)) {
                if (Read(TaskKey, "Debugger") != "") return 22;
                Run(exe, "--argus-taskmgr-manage enable " + sid + " " + pid + " " + born);
                Save(RouteOwner, sid);
            }
            if (!Same(Read(TaskKey, "Debugger"), Launcher) ||
                !Matches(Path.Combine(Protected, "argus-taskmgr-ui.exe"), ArgusHash))
                throw new InvalidOperationException();
            return 0;
        } catch {
            if (fresh && !Same(Read(TaskKey, "Debugger"), Launcher)) Restore(exe, sid);
            throw;
        }
    }

    // No paths, service names, general commands or user-supplied programs are accepted.
    public static int Main(string[] args) {
        int pid;
        long born;
        if (args.Length != 5 || (args[0] != "install" && args[0] != "skip") ||
            (args[1] != "enable" && args[1] != "restore" && args[1] != "keep") ||
            !Int32.TryParse(args[3], NumberStyles.None, CultureInfo.InvariantCulture, out pid) || pid <= 0 ||
            !Int64.TryParse(args[4], NumberStyles.None, CultureInfo.InvariantCulture, out born) || born <= 0)
            return 87;
        string sid = args[2], folder = null;
        try {
            using (var self = WindowsIdentity.GetCurrent())
            using (var caller = Process.GetProcessById(pid)) {
                if (!Environment.Is64BitProcess || !new WindowsPrincipal(self).IsInRole(WindowsBuiltInRole.Administrator) ||
                    self.User.Value != sid || !self.User.IsAccountSid() ||
                    caller.SessionId != Process.GetCurrentProcess().SessionId ||
                    caller.StartTime.ToFileTimeUtc() != born || caller.HasExited) return 5;
                string dir = Path.Combine(Programs, "Achmage Wing Setup " + Guid.NewGuid().ToString("N"));
                if (Directory.Exists(dir)) return 24;
                Directory.CreateDirectory(dir);
                if ((File.GetAttributes(dir) & FileAttributes.ReparsePoint) != 0) return 24;
                folder = dir;
                string argus = args[1] == "keep" ? null : Stage(dir, @"apps\Argus.exe", ArgusHash);
                if (args[0] == "install" && !HasService("AchmageWingMaintenance"))
                    Run(Stage(dir, "wing-keeper.exe", KeeperHash), "install " + sid);
                if (args[1] == "enable") return Enable(argus, sid, pid, born);
                if (args[1] == "restore") Restore(argus, sid);
            }
            return 0;
        } catch (UnauthorizedAccessException) { return 5; }
          catch (InvalidDataException) { return 13; }
          catch (Exception) { return 31; }
        finally {
            if (folder != null) {
                foreach (string name in new [] { "wing-keeper.exe", "Argus.exe" }) {
                    try { File.Delete(Path.Combine(folder, name)); } catch (IOException) {}
                }
                try { Directory.Delete(folder, false); } catch (IOException) {}
            }
        }
    }
}
