"""Run the real Wing.nsi with a stand-in for aw.exe.

Every folder, menu and registry path of the script is replaced by one that belongs to this test.
The stand-in only writes down how it was called and returns the exit code that a case asks for, so
all paths through setup and removal can run: also the ones that need something to go wrong.
"""
from contextlib import contextmanager
import ctypes
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import uuid
import winreg

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import package

KEY = r"Software\Microsoft\Windows\CurrentVersion\Uninstall\AchmageWing"
STUB = r"""
using System;
using System.IO;
using System.Text;
static class Stub {
  static int Main(string[] a) {
    var here = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
    var live = Path.Combine(Path.GetDirectoryName(here), "Achmage Wing");
    var home = Environment.GetEnvironmentVariable("WING_TEST_HOME");
    File.AppendAllText(Path.Combine(home, "calls.txt"), "@VERSION@ " + string.Join(" ", a)
      + (Environment.GetEnvironmentVariable("WING_SILENT") == "1" ? " silent" : "") + "\n");
    foreach (var rule in (Environment.GetEnvironmentVariable("WING_TEST_EXIT") ?? "").Split(';')) {
      if (!rule.StartsWith(a[0] + "=")) continue;
      Directory.CreateDirectory(Path.Combine(home, @"Local\Achmage\Wing"));
      File.WriteAllText(Path.Combine(home, @"Local\Achmage\Wing\setup-error.txt"), "이유", new UnicodeEncoding(false, false));
      return int.Parse(rule.Substring(a[0].Length + 1));
    }
    // What wing.ps1 does in this step. tests/rollback.ps1 covers the script itself.
    if (a[0] == "stage") {
      if (Directory.Exists(live + ".wing-backup")) Directory.Delete(live + ".wing-backup", true);
      if (Directory.Exists(live) && Directory.GetFileSystemEntries(live).Length > 0 && !File.Exists(Path.Combine(live, "inventory.json"))) Directory.Move(live, live + ".wing-left-1");
    }
    return 0;
  }
}
"""


def compiler():
    path = Path(os.environ["SystemRoot"]) / "Microsoft.NET/Framework64/v4.0.30319/csc.exe"
    if not path.is_file():
        raise RuntimeError("Windows .NET Framework x64 compiler not found")
    return str(path)


class Sandbox:
    def __init__(self, home):
        self.home = home
        self.key = r"Software\AchmageWingTest-" + uuid.uuid4().hex
        self.live = home / "Local/Programs/Achmage Wing"
        self.menu = home / "Menu/Achmage Wing"
        self.data = home / "Local/Achmage/Wing"
        self.setup = {version: self.build(version) for version in ("1.4.0", package.VERSION)}

    def build(self, version):
        """A setup of this version: the script as it ships, in folders of the test."""
        root = self.home / ("build-" + version)
        payload = root / "out/payload"
        (payload / "bar").mkdir(parents=True)
        (root / "installer").mkdir()
        shutil.copyfile(ROOT / "LICENSE", root / "LICENSE")
        text = (ROOT / "installer/Wing.nsi").read_text(encoding="utf-8-sig")
        for real, own in (("$LOCALAPPDATA", str(self.home / "Local")), ("$SMPROGRAMS", str(self.home / "Menu")), (KEY, self.key)):
            assert real in text
            text = text.replace(real, own)
        for other in ("$LOCALAPPDATA", "$APPDATA", "$SMPROGRAMS", "$PROGRAMFILES", "$PROFILE", "$DESKTOP", KEY):
            assert other not in text
        # A build server may run this with all rights of an administrator, which setup refuses.
        asked = "  System::Call 'kernel32::CloseHandle(p r3)'\n"
        assert text.count(asked) == 1
        text = text.replace(asked, asked + "  ReadEnvStr $4 WING_TEST_TOKEN\n")
        # Ten seconds for each folder that does not move are too long here.
        assert text.count("${ForEach} $9 1 40 + 1") == 1
        text = text.replace("${ForEach} $9 1 40 + 1", "${ForEach} $9 1 4 + 1")
        (root / "installer/Wing.nsi").write_text(text, encoding="utf-8")
        source = root / "stub.cs"
        source.write_text(STUB.replace("@VERSION@", version), encoding="utf-8-sig")
        subprocess.run([compiler(), "/nologo", "/target:exe", "/out:" + str(payload / "aw.exe"), str(source)], check=True)
        (payload / "bar/smooth.exe").write_text("taskbar " + version)
        (payload / ("only-" + version + ".txt")).write_text(version)
        (payload / "inventory.json").write_text(json.dumps({}))
        nsis = os.environ.get("MAKENSIS") or shutil.which("makensis")
        if not nsis:
            raise RuntimeError("Set MAKENSIS to the NSIS 3 Unicode compiler")
        package.manifest(payload, root / "out/remove.nsh")
        subprocess.run([nsis, "/V2", "/INPUTCHARSET", "UTF8", "/DVERSION=" + version, str(root / "installer/Wing.nsi")],
                       check=True, cwd=root / "installer")
        return root / f"out/Achmage-Wing-Setup-{version}-x64.exe"

    def execute(self, command, exits, token="3"):
        log = self.home / "calls.txt"
        log.unlink(missing_ok=True)
        env = dict(os.environ, WING_TEST_HOME=str(self.home), WING_TEST_EXIT=exits, WING_TEST_TOKEN=token)
        env.pop("WING_SILENT", None)
        code = subprocess.run(command, env=env, timeout=120).returncode
        return code, log.read_text().splitlines() if log.exists() else []

    def install(self, version=package.VERSION, *options, exits="", token="3"):
        """Token 3 is a user who works without administrator rights, 2 is Run as administrator."""
        return self.execute([str(self.setup[version]), "/S", *options], exits, token)

    def remove(self, *options, exits=""):
        # The original would copy itself to a temporary folder and return at once.
        copy = self.home / "remove.exe"
        shutil.copyfile(self.live / "Uninstall.exe", copy)
        # NSIS takes everything after _?= as the folder, without quotation marks.
        return self.execute(f'"{copy}" /S {" ".join(options)} _?={self.live}', exits)

    def registered(self):
        try:
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, self.key) as key:
                return winreg.QueryValueEx(key, "DisplayVersion")[0]
        except FileNotFoundError:
            return None

    def folder(self, suffix):
        return self.live.with_name(self.live.name + suffix)

    @contextmanager
    def app_in_folder(self):
        """An app that the taskbar opened. It has the installation folder as its working folder."""
        with subprocess.Popen(["ping", "-n", "120", "127.0.0.1"], cwd=self.live, stdout=subprocess.PIPE) as app:
            # A program takes its working folder while it starts, not before. Its first line shows that it has.
            app.stdout.readline()
            try:
                yield
            finally:
                app.kill()

    def clean(self):
        for path in (self.home / "Local", self.home / "Menu"):
            shutil.rmtree(path, ignore_errors=True)
        try:
            winreg.DeleteKey(winreg.HKEY_CURRENT_USER, self.key)
        except FileNotFoundError:
            pass


def main():
    new, old = package.VERSION, "1.4.0"
    passed = 0

    def check(label, value, expected):
        nonlocal passed
        if value != expected:
            raise RuntimeError(f"{label}: expected {expected!r}, got {value!r}")
        passed += 1

    def calls(version, *names):
        return [f"{version} {name} silent" for name in names]

    with tempfile.TemporaryDirectory(prefix="wing-flow-") as tmp:
        box = Sandbox(Path(tmp).resolve())

        def state(label, version, entry=None, leftovers=()):
            """Which version is in place, what Installed apps shows, and which other folders exist."""
            entry = version if entry is None else entry
            check(label + ": files", (box.live / f"only-{version}.txt").is_file() if version else box.live.exists(), bool(version))
            if version:
                check(label + ": taskbar", (box.live / "bar/smooth.exe").read_text(), "taskbar " + version)
                check(label + ": remover", (box.live / "Uninstall.exe").is_file(), True)
            check(label + ": Installed apps", box.registered(), entry or None)
            check(label + ": Start menu", len(list(box.menu.glob("*.lnk"))) if box.menu.exists() else 0, 6 if entry else 0)
            programs = box.live.parent
            others = sorted(p.name.removeprefix(box.live.name) for p in programs.iterdir() if p != box.live) if programs.exists() else []
            check(label + ": other folders", others, sorted(leftovers))

        try:
            label = "same name in a backup and an interrupted installation"
            box.install(old)
            backup = box.folder(".wing-backup")
            box.live.rename(backup)
            (backup / "notes").mkdir()
            (backup / "notes/mine.txt").write_text("before")
            (box.live / "notes").mkdir(parents=True)
            (box.live / "notes/mine.txt").write_text("after")
            (backup / "mine.txt").write_text("older")
            (box.live / "mine.txt").write_text("newer")
            check(label, box.install(exits="install=1"), (1, calls(new, "stage", "install", "recover") + calls(old, "start")))
            saved = box.folder(".wing-left-1")
            check(label + ": root copies", [(d / "mine.txt").read_text() for d in (box.live, saved)], ["older", "newer"])
            check(label + ": nested copies", [(d / "notes/mine.txt").read_text() for d in (box.live, saved)], ["before", "after"])
            state(label, old, leftovers=[".wing-left-1"])
            box.clean()

            label = "a locked inventory stops the move before any other file leaves"
            box.install(old)
            kernel = ctypes.WinDLL("kernel32", use_last_error=True)
            kernel.FindFirstChangeNotificationW.restype = ctypes.c_void_p
            with box.app_in_folder(), (box.live / "inventory.json").open("rb"):
                # FILE_NOTIFY_CHANGE_FILE_NAME catches a move even if rollback puts the file back.
                handle = ctypes.c_void_p(kernel.FindFirstChangeNotificationW(str(box.live), True, 1))
                if handle.value in (None, ctypes.c_void_p(-1).value):
                    raise ctypes.WinError(ctypes.get_last_error())
                try:
                    check(label, box.install(), (1, calls(new, "stage") + calls(old, "start")))
                    check(label + ": no move", kernel.WaitForSingleObject(handle, 0), 258)
                finally:
                    kernel.FindCloseChangeNotification(handle)
            check(label + ": old launcher", (box.live / "aw.exe").is_file(), True)
            box.clean()

            label = "started as administrator"
            check(label, box.install(token="2"), (1603, []))
            state(label, None)
            label = "first setup"
            check(label, box.install(), (0, calls(new, "stage", "install", "finish")))
            state(label, new)
            label = "the same version again"
            check(label, box.install(), (0, calls(new, "stage", "install", "finish", "retire")))
            state(label, new, leftovers=[".wing-backup"])
            label = "an older setup over a newer version"
            check(label, box.install(old), (1638, []))
            state(label, new, leftovers=[".wing-backup"])
            box.clean()

            box.install(old)
            label = "upgrade"
            check(label, box.install(), (0, calls(new, "stage", "install", "finish", "retire")))
            state(label, new, leftovers=[".wing-backup"])
            check(label + ": no file of the old version", (box.live / f"only-{old}.txt").exists(), False)
            check(label + ": old copy", (box.folder(".wing-backup") / f"only-{old}.txt").exists(), True)
            box.clean()

            for version, code in (("1.0.0-dev.1", 0), ("", 0), ("1.10.0", 1638)):
                box.install(old)
                with winreg.OpenKey(winreg.HKEY_CURRENT_USER, box.key, 0, winreg.KEY_WRITE) as key:
                    winreg.SetValueEx(key, "DisplayVersion", 0, winreg.REG_SZ, version)
                check(f"over version {version!r}", box.install()[0], code)
                box.clean()

            label = "after a setup that stopped while copying"
            shutil.copytree(box.home / f"build-{old}/out/payload", box.folder(".wing-next"))
            check(label, box.install(), (0, calls(new, "stage", "install", "finish")))
            check(label, (box.live / "bar/smooth.exe").read_text(), "taskbar " + new)
            box.clean()

            box.install(old)
            box.live.rename(box.folder(".wing-backup"))
            label = "after an upgrade that stopped between two renames, one that cannot connect"
            check(label, box.install(exits="install=1"), (1, calls(new, "stage", "install", "recover") + calls(old, "start")))
            state(label, old)
            box.live.rename(box.folder(".wing-backup"))
            label = "after an upgrade that stopped between two renames"
            check(label, box.install(), (0, calls(new, "stage", "install", "finish", "retire")))
            state(label, new, leftovers=[".wing-backup"])
            box.clean()

            box.install(old)
            box.folder(".wing-backup").mkdir()
            for name in ("inventory.json", "aw.exe"):
                (box.live / name).rename(box.folder(".wing-backup") / name)
            label = "after an upgrade that stopped while the old files went out, one that cannot connect"
            check(label, box.install(exits="install=1"), (1, calls(new, "stage", "install", "recover") + calls(old, "start")))
            state(label, old)
            box.clean()

            box.install(old)
            with box.app_in_folder():
                label = "an upgrade that cannot connect, with an app in the folder"
                check(label, box.install(exits="install=1"), (1, calls(new, "stage", "install", "recover") + calls(old, "start")))
                state(label, old)
                label = "an upgrade with an app in the folder"
                check(label, box.install(), (0, calls(new, "stage", "install", "finish", "retire")))
                state(label, new, leftovers=[".wing-backup"])
                check(label + ": no file of the old version", (box.live / f"only-{old}.txt").exists(), False)
                check(label + ": old copy", (box.folder(".wing-backup") / f"only-{old}.txt").exists(), True)
                label = "an app in the folder and a stop halfway"
                shutil.rmtree(box.folder(".wing-backup"))
                box.folder(".wing-backup").mkdir()
                for path in list(box.live.iterdir()):
                    path.rename(box.folder(".wing-backup") / path.name)
                check(label, box.install(), (0, calls(new, "stage", "install", "finish", "retire")))
                state(label, new, leftovers=[".wing-backup"])
                shutil.rmtree(box.folder(".wing-backup"))
                label = "removal with an app in the folder"
                check(label, box.remove(), (0, calls(new, "unregister")))
                check(label + ": files", list(box.live.iterdir()), [])
                check(label + ": Installed apps", box.registered(), None)
                label = "and the next setup after it"
                check(label, box.install(), (0, calls(new, "stage", "install", "finish")))
                state(label, new)
            box.clean()

            box.install(old)
            with open(box.live / "bar/smooth.exe", "rb"):
                label = "a file in use"
                check(label, box.install(), (1, calls(new, "stage") + calls(old, "start")))
                state(label, old)
                with box.app_in_folder():
                    label = "a file in use and an app in the folder"
                    check(label, box.install(), (1, calls(new, "stage") + calls(old, "start")))
                    state(label, old)
            box.clean()

            box.live.mkdir(parents=True)
            (box.live / "mine.txt").write_text("mine")
            box.menu.mkdir(parents=True)
            label = "files of someone else in the folder"
            check(label, box.install(), (0, calls(new, "stage", "install", "finish")))
            state(label, new, leftovers=[".wing-left-1"])
            check(label, (box.folder(".wing-left-1") / "mine.txt").read_text(), "mine")
            box.clean()

            label = "a first setup that cannot connect"
            box.data.mkdir(parents=True, exist_ok=True)
            (box.data / "setup.log").write_text("why")
            check(label, box.install(exits="install=1"), (1, calls(new, "stage", "install", "unregister")))
            state(label, None)
            check(label + ": the log stays", (box.data / "setup.log").read_text(), "why")
            label = "a first setup that cannot connect or go back"
            check(label, box.install(exits="install=1;unregister=1"), (1, calls(new, "stage", "install", "unregister")))
            state(label, new)
            label = "and the next setup after it"
            check(label, box.install(), (0, calls(new, "stage", "install", "finish", "retire")))
            box.clean()

            label = "the window with the features closed"
            check(label, box.install(new, "/CUSTOM", exits="configure=2"), (1, calls(new, "stage", "configure")))
            state(label, None)

            box.install(old)
            label = "an upgrade that cannot connect"
            check(label, box.install(exits="install=1"), (1, calls(new, "stage", "install", "recover") + calls(old, "start")))
            state(label, old)
            label = "an upgrade with an app still open"
            check(label, box.install(exits="stage=1"), (1, calls(new, "stage") + calls(old, "start")))
            state(label, old)
            box.clean()

            box.install(old)
            label = "rollback cannot restart the previous version"
            check(label, box.install(exits="install=1;start=1"), (1, calls(new, "stage", "install", "recover") + calls(old, "start")))
            state(label, old, leftovers=[".wing-next"])
            box.clean()

            label = "approval declined"
            check(label, box.install(exits="finish=1"), (3, calls(new, "stage", "install", "finish")))
            state(label, new)
            label = "no approval requested"
            check(label, box.install(new, "/DEFERMAINTENANCE"), (0, calls(new, "stage", "install", "retire")))

            label = "removal declined"
            check(label, box.remove(exits="unregister=1"), (1, calls(new, "unregister")))
            state(label, new, leftovers=[".wing-backup"])
            shutil.rmtree(box.folder(".wing-backup"))
            label = "removal"
            (box.data / "setup.log").write_text("what happened")
            check(label, box.remove(), (0, calls(new, "unregister")))
            state(label, None)
            check(label + ": the log goes last", box.data.parent.exists(), False)
            label = "setup after a removal"
            check(label, box.install(), (0, calls(new, "stage", "install", "finish")))
            label = "removal with all settings"
            check(label, box.remove("/PURGE"), (0, calls(new, "unregister --all")))
            state(label, None)

            box.install()
            (box.live / "aw.exe").unlink()
            label = "the rest of a removal that stopped"
            check(label, box.remove(), (0, []))
            state(label, None)
        finally:
            box.clean()
    print(f"Passed {passed} checks of setup, upgrade, recovery and removal")


if __name__ == "__main__":
    main()
