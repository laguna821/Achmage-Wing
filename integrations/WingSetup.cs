// One short-lived, interactive installation elevation. Runs only our two
// hash-pinned payloads, through their documented fixed maintenance commands.
// Argus owns its launch probe, recovery journal and Windows registration.
using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.ServiceProcess;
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
            string owner = File.ReadAllText(Path.Combine(Protected, "owner.sid")).Trim();
            if (owner != sid) {
                // A confirmed external owner is a conflict. Unreadable or invalid records still fail.
                if (!fresh && installedBy == "" && enabledBy == "" && OtherAccount(owner, sid)) return 21;
                throw new UnauthorizedAccessException();
            }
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

    // Fixed optional integrations. The administrator-owned journal stores only an
    // owner SID and a known prior running state. Never replay a saved command line.
    const string Hp = "HpTouchpointAnalyticsService";
    const string HpKey = @"SYSTEM\CurrentControlSet\Services\" + Hp;
    const string RunKey = @"SOFTWARE\Microsoft\Windows\CurrentVersion\Run";
    static bool Own(string key, string sid) { return Read(Receipt, key) == sid; }
    // ImagePath is usually REG_EXPAND_SZ. Read() intentionally returns raw
    // data, so expand only a leading SystemRoot against Windows' own path.
    static string HpImage(string raw) {
        string path = raw.Trim('"');
        const string token = "%SystemRoot%";
        if (path.StartsWith(token + @"\", StringComparison.OrdinalIgnoreCase))
            path = Environment.GetFolderPath(Environment.SpecialFolder.Windows) + path.Substring(token.Length);
        string repo = Path.Combine(Environment.SystemDirectory, @"DriverStore\FileRepository\hpanalyticscomp.inf_");
        const string tail = @"\x64\TouchpointAnalyticsClientService.exe";
        if (!path.StartsWith(repo, StringComparison.OrdinalIgnoreCase) ||
            !path.EndsWith(tail, StringComparison.OrdinalIgnoreCase) ||
            path.Length <= repo.Length + tail.Length) return "";
        string folder = path.Substring(repo.Length, path.Length - repo.Length - tail.Length);
        foreach (char c in folder)
            if (!(c >= '0' && c <= '9' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c == '_')) return "";
        return path;
    }
    static void SetHp(bool on, string sid) {
        const string owner = "PowerHP";
        bool ours = Own(owner, sid);
        if (!ours && (!on || Read(Receipt, owner) != "")) return;
        if (!HasService(Hp)) { if (ours && !on) Save(owner, null); return; }
        string path = HpImage(Read(HpKey, "ImagePath"));
        if (path.Length == 0 || !File.Exists(path)) return;
        using (var key = Registry.LocalMachine.OpenSubKey(HpKey))
        using (var svc = new ServiceController(Hp)) {
            int start = (int)key.GetValue("Start", 0);
            if (on && !ours) {
                if (start != 2 || (int)key.GetValue("DelayedAutoStart", 0) != 0 ||
                    svc.DependentServices.Length != 0) return;
                if (svc.Status != ServiceControllerStatus.Running && svc.Status != ServiceControllerStatus.Stopped) return;
                Save("PowerHPRunning", svc.Status == ServiceControllerStatus.Running ? "1" : "0");
                Save(owner, sid);
                Run(Path.Combine(Environment.SystemDirectory, "sc.exe"), "config " + Hp + " start= demand");
                if (svc.Status == ServiceControllerStatus.Running) {
                    svc.Stop();
                    svc.WaitForStatus(ServiceControllerStatus.Stopped, TimeSpan.FromSeconds(20));
                }
            } else if (!on && ours) {
                if (start == 3) {
                    Run(Path.Combine(Environment.SystemDirectory, "sc.exe"), "config " + Hp + " start= auto");
                    if (Read(Receipt, "PowerHPRunning") == "1" && svc.Status == ServiceControllerStatus.Stopped) {
                        svc.Start();
                        svc.WaitForStatus(ServiceControllerStatus.Running, TimeSpan.FromSeconds(20));
                    }
                }
                Save(owner, null);
                Save("PowerHPRunning", null);
            }
        }
    }
    static void SetMuse(bool on, string sid) {
        const string owner = "PowerMuse";
        string app = Path.Combine(Programs, @"MuseHub\current\MuseHub.exe");
        string line = "\"" + app + "\" \"----ms-protocol:ms-encodedlaunch:App?ContractId=Windows.StartupTask&TaskId=MuseHub\"";
        using (var key = Registry.LocalMachine.OpenSubKey(RunKey, true)) {
            if (key == null) return;
            if (on && Read(Receipt, owner) == "" && File.Exists(app) && Read(RunKey, "MuseHub") == line
                && key.GetValueKind("MuseHub") == RegistryValueKind.String) {
                Save(owner, sid);
                key.DeleteValue("MuseHub", false);
            } else if (!on && Own(owner, sid)) {
                if (File.Exists(app) && key.GetValue("MuseHub") == null)
                    key.SetValue("MuseHub", line, RegistryValueKind.String);
                Save(owner, null);
            }
        }
    }
    // IsAccountSid is false for a work or school account (Microsoft Entra ID).
    static bool Person(SecurityIdentifier user) {
        return user.IsAccountSid() || user.Value.StartsWith("S-1-12-1-", StringComparison.Ordinal);
    }
    internal static bool OtherAccount(string text, string sid) {
        try {
            var user = new SecurityIdentifier(text);
            return user.Value == text && user.Value != sid && Person(user);
        } catch (ArgumentException) { return false; }
    }
    static void SetDvr(bool on, string sid) {
        const string owner = "PowerAMD";
        bool ours = Own(owner, sid);
        if (!ours && (!on || Read(Receipt, owner) != "")) return;
        string file = Path.Combine(Programs, @"AMD\CNext\CNext\RSServCmd.exe");
        if (!File.Exists(file)) { if (!on && ours) Save(owner, null); return; }
        dynamic service = Activator.CreateInstance(Type.GetTypeFromProgID("Schedule.Service"));
        service.Connect();
        dynamic task;
        try { task = service.GetFolder(@"\").GetTask("StartDVR"); }
        catch (System.Runtime.InteropServices.COMException ex) {
            if (ex.ErrorCode != unchecked((int)0x80070002)) throw;
            return;
        } catch (FileNotFoundException) { return; }
        dynamic actions = task.Definition.Actions;
        if ((int)actions.Count != 1 || (int)actions[1].Type != 0 ||
            !Same(((string)actions[1].Path).Trim('"'), file) ||
            !String.IsNullOrEmpty((string)actions[1].Arguments)) return;
        if (on && !ours && (bool)task.Enabled) {
            Save(owner, sid);
            task.Enabled = false;
        } else if (!on && ours) {
            if (!(bool)task.Enabled) task.Enabled = true;
            Save(owner, null);
        }
    }
    // Edge policies are protected even in HKCU on Windows 11. Respect either
    // administrative hive and only remove a matching value we created.
    const string EdgeKey = @"Software\Policies\Microsoft\Edge";
    static void Edge(string mode, string sid) {
        if (mode == "keep") return;
        bool normal = mode == "normal";
        string receipt = "EdgeMode_" + sid;
        string owned = Read(Receipt, receipt);
        using (var machine = Registry.LocalMachine.OpenSubKey(EdgeKey))
        using (var user = Registry.CurrentUser.OpenSubKey(EdgeKey)) {
            if (normal && owned == "") return;
            foreach (string k in new[] { "SleepingTabsEnabled", "SleepingTabsTimeout" }) {
                if (!normal && machine != null && machine.GetValue(k) != null) return;
                if (!normal && owned == "" && user != null && user.GetValue(k) != null) return;
            }
        }
        using (var key = Registry.CurrentUser.CreateSubKey(EdgeKey)) {
            string previous = owned == "extreme" ? "30" : "300";
            string delay = mode == "extreme" ? "30" : "300";
            object active = key.GetValue("SleepingTabsEnabled");
            object timeout = key.GetValue("SleepingTabsTimeout");
            bool sameActive = active is int && (int)active == 1;
            bool sameDelay = timeout is int && timeout.ToString() == previous;
            if (normal) {
                if (sameActive) key.DeleteValue("SleepingTabsEnabled", false);
                if (sameDelay) key.DeleteValue("SleepingTabsTimeout", false);
                Save(receipt, null);
                return;
            }
            if (owned != "" && !(sameActive && sameDelay)) return;
            if (owned == "" && (active != null || timeout != null)) return;
            Save(receipt, mode);
            try {
                key.SetValue("SleepingTabsTimeout", Int32.Parse(delay, CultureInfo.InvariantCulture), RegistryValueKind.DWord);
                key.SetValue("SleepingTabsEnabled", 1, RegistryValueKind.DWord);
            } catch {
                if (timeout == null) key.DeleteValue("SleepingTabsTimeout", false);
                else key.SetValue("SleepingTabsTimeout", timeout, RegistryValueKind.DWord);
                Save(receipt, owned == "" ? null : owned);
                throw;
            }
        }
    }
    static void Vendors(bool on, string sid) {
        SetDvr(on, sid);
        SetMuse(on, sid);
        SetHp(on, sid);
    }
    // No paths, service names, general commands or user-supplied programs are accepted.
    public static int Main(string[] args) {
        int pid;
        long born;
        if ((args.Length != 5 && args.Length != 7) ||
            (args.Length == 7 && ((args[5] != "vendors-on" && args[5] != "vendors-off" && args[5] != "keep") ||
                (args[6] != "normal" && args[6] != "saver" && args[6] != "extreme" && args[6] != "keep"))) ||
            (args[0] != "install" && args[0] != "skip") ||
            (args[1] != "enable" && args[1] != "restore" && args[1] != "keep") ||
            !Int32.TryParse(args[3], NumberStyles.None, CultureInfo.InvariantCulture, out pid) || pid <= 0 ||
            !Int64.TryParse(args[4], NumberStyles.None, CultureInfo.InvariantCulture, out born) || born <= 0)
            return 87;
        string sid = args[2], folder = null;
        int result = 0;
        try {
            using (var self = WindowsIdentity.GetCurrent())
            using (var caller = Process.GetProcessById(pid)) {
                if (!Environment.Is64BitProcess || !new WindowsPrincipal(self).IsInRole(WindowsBuiltInRole.Administrator) ||
                    self.User.Value != sid || !Person(self.User) ||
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
                // Task Manager may belong to another account or program. The rest does not depend on it.
                if (args[1] == "enable") result = Enable(argus, sid, pid, born);
                if (args.Length == 7) Edge(args[6], sid);
                if (args.Length == 7 && args[5] != "keep") {
                    bool on = args[5] == "vendors-on";
                    try { Vendors(on, sid); }
                    catch {
                        if (on) Vendors(false, sid);
                        return 32;
                    }
                }
                if (args[1] == "restore") Restore(argus, sid);
            }
            return result;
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
