import hashlib
import json
from pathlib import Path
import sys
import tempfile
import tomllib
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import acceptance
import package

class Distribution(unittest.TestCase):
    def test_shell_launch_does_not_create_a_console(self):
        setup = (ROOT/"installer/Wing.nsi").read_text(encoding="utf8")
        manager = (ROOT/"installer/wing.ps1").read_text(encoding="utf8")
        patch = (ROOT/"patches/smooth.patch").read_text(encoding="utf8")
        self.assertIn('+#![windows_subsystem = "windows"]', patch)
        self.assertIn(".creation_flags(0x08000000).spawn()", patch)
        for action in ("settings", "rescue", "start"):
            self.assertIn(r'"$INSTDIR\bar\smooth.exe" "--wing ' + action + '"', setup)
        self.assertIn("""Set-RunValue 'AchmageWing' ('"'+$Bar+'" --wing start')""", manager)
        self.assertNotIn('windows_subsystem = "windows"', (ROOT/"core/main.rs").read_text(encoding="utf8"))

    def test_fullscreen_profiles(self):
        for name in ("single", "side", "stacked"):
            with self.subTest(layout=name):
                config = tomllib.loads((ROOT/"profiles"/f"{name}.toml").read_text(encoding="utf8"))
                self.assertTrue(config["behavior"]["fullscreen_follows_focus"])
                self.assertTrue(config["behavior"]["focus_wrap"])
                self.assertEqual(config["animation"]["easing"], "ease_in_out")
                self.assertEqual(config["animation"]["scroll_duration_ms"], 150)
                self.assertEqual(config["animation"]["workspace_switch_duration_ms"], 205)
                self.assertEqual(config["hotkeys"]["Win+F"], "toggle_fullscreen")
                for side in ("Left", "Right"):
                    self.assertEqual(config["hotkeys"][f"Win+{side}"], f"focus_{side.lower()}")

    def test_desktop_selection_and_new_tiles_ship_together(self):
        smooth = (ROOT/"patches/smooth.patch").read_text(encoding="utf8")
        desktop = (ROOT/"patches/LeopardWM.patch").read_text(encoding="utf8")
        self.assertIn('self.commit_switch(h)', smooth)
        self.assertIn('self.commit_switch(h),', smooth)
        self.assertIn('"type":"wing_activate"', smooth)
        self.assertIn("IpcCommand::WingActivate", desktop)
        self.assertIn("wing_new_app_inherits_both_fullscreen_modes", desktop)
        self.assertIn("wing_new_app_pushes_neighbors_without_shrinking", desktop)
        self.assertIn("wing_selection_keeps_display_and_size", desktop)
        self.assertIn("wing_cross_display_drop_uses_pointer", desktop)
        self.assertIn("wing_drop_into_tiled_monitor_moves_only_selected_peer", desktop)

    def test_search_is_embedded(self):
        self.assertEqual(set(package.LOCK["downloads"]), {"Argus", "PowerShell"})
        targets = [ROOT/"core/main.rs", ROOT/"scripts/package.py", *list((ROOT/"installer").iterdir())]
        for path in targets:
            self.assertNotRegex(path.read_text(encoding="utf-8-sig").lower(), "everything|msiexec")
        patch = (ROOT/"patches/rustyfiles.patch").read_text(encoding="utf8")
        self.assertIn("-pub mod everything;", patch)
        self.assertIn("-    if rf_win::everything::available()", patch)
        self.assertIn("+pub mod wing_search;", patch)
        plus = "\n".join(l[1:] for l in patch.splitlines() if l.startswith("+") and not l.startswith("+++"))
        self.assertNotIn("everything::", plus.lower())
        self.assertIn((ROOT/"integrations/wing_search.rs").read_text(encoding="utf8").strip(), plus)
        core = (ROOT/"core/main.rs").read_text(encoding="utf8")
        self.assertIn('.env("RUSTYFILES_INDEX", "1")',core)
        self.assertIn('"WING_NAME_INDEX"',core)
    def test_native_smooth_settings(self):
        catalog = (ROOT/"installer/features.json").read_text(encoding="utf8")
        rows = json.loads(catalog)
        self.assertEqual(len({e["key"] for e in rows}), 24)
        self.assertEqual({e["group"] for e in rows}, {0,1,2,3})
        patch = (ROOT/"patches/smooth.patch").read_text(encoding="utf8")
        plus = "\n".join(line[1:] for line in patch.splitlines() if line.startswith("+") and not line.startswith("+++"))
        for text in [catalog, (ROOT/"integrations/smooth-wing.rs").read_text(encoding="utf8"),
                     (ROOT/"integrations/smooth-switcher.rs").read_text(encoding="utf8"),
                     (ROOT/"integrations/smooth-options.rs").read_text(encoding="utf8"),
                     (ROOT/"integrations/smooth-pages.rs").read_text(encoding="utf8")]:
            self.assertIn(text.strip(), plus)
        self.assertGreaterEqual(plus.count("What::Settings(Page::entry())"), 5)
        self.assertTrue(all(e["key"].isascii() and "|" in e["label"] for e in rows))
        self.assertIn('cmd.arg("-Selection")', (ROOT/"core/main.rs").read_text(encoding="utf8"))
    def test_launcher_and_association_contract(self):
        installer = (ROOT/"installer/vicinae.ps1").read_text(encoding="utf8")
        opener = (ROOT/"core/opener.rs").read_text(encoding="utf8")
        packer = (ROOT/"scripts/package.py").read_text(encoding="utf8")
        self.assertIn('#![windows_subsystem = "windows"]', opener)
        for app in ("Files", "Notepad", "Calculator", "PhotoView", "Media Player", "Capture", "Argus"):
            self.assertIn("app='Wing " + app + "'", installer)
            self.assertIn('"wing ' + app.lower() + '"', opener)
            self.assertIn('"' + app + '"', packer)
        self.assertIn("Sync-WingVicinae @{}", (ROOT/"installer/wing.ps1").read_text(encoding="utf8"))
        self.assertIn("wing_open::open(path)", (ROOT/"patches/rustyfiles.patch").read_text(encoding="utf8"))

    def test_ieumoffice_file_types(self):
        rows = json.loads((ROOT / "installer/features.json").read_text(encoding="utf8"))
        catalog = next(row for row in rows if row["key"] == "associations")["ieumOffice"]
        self.assertCountEqual(catalog["extensions"],
                              "docx odt xlsx xlsm xls csv tsv ods pptx pdf md markdown txt json html htm xmind hwp hwpx epub drawio dio vsdx whiteboard voicenote excalidraw png jpg jpeg webp gif bmp mm twd doc dot ppt".split())
        self.assertCountEqual(catalog["doubleExtensions"],
                              ["drawio.svg", "drawio.png", "excalidraw.svg", "excalidraw.png"])
        self.assertTrue({"svg", "log", "exe", "lnk", "rtf", "odp"}.isdisjoint(catalog["extensions"]))
        page = (ROOT / "integrations/smooth-pages.rs").read_text(encoding="utf8")
        self.assertIn("registeredAppMachine=IeumOffice", page)
        self.assertIn('Act::Wing("defaults",0)', page)
        self.assertIn('TXT · LOG', page)
        router = (ROOT / "patches/rustyfiles.patch").read_text(encoding="utf8")
        self.assertIn('feature["ieumOffice"]', router)
        self.assertIn('office_installation()', router)

    def test_pins(self):
        for row in package.LOCK["sources"].values():
            self.assertRegex(row["commit"],"^[a-f0-9]{40}$")
        for row in package.LOCK["downloads"].values():
            self.assertRegex(row["sha256"],"^[a-f0-9]{64}$")
            self.assertTrue(row["url"].startswith("https://"))
    def test_no_second_bar_or_file_manager(self):
        self.assertEqual(set(package.BINARIES["WinRust"].values()),
                         {"apps/wintools","apps/photoview","capture/wing-capture"})
        self.assertEqual(list(package.BINARIES["smooth"].values()), ["bar/smooth"])
        self.assertEqual(list(package.BINARIES["rustyfiles"].values()), ["files/rustyfiles"])
    def test_explicit_removal(self):
        with tempfile.TemporaryDirectory() as t:
            parent = Path(t)
            path = parent/"payload"/"한글 폴더"
            path.mkdir(parents=True)
            (path/"a.txt").write_text("test")
            out = parent/"remove.nsh"
            self.assertEqual(package.manifest(parent/"payload",out),1)
            lines = out.read_text(encoding="utf-8-sig").splitlines()
            self.assertEqual(lines,[r'Delete "$INSTDIR\한글 폴더\a.txt"',r'RMDir "$INSTDIR\한글 폴더"'])
    def test_archive_traversal(self):
        with tempfile.TemporaryDirectory() as t:
            folder = Path(t)
            with zipfile.ZipFile(folder/"bad.zip","w") as z:
                z.writestr("../escape.txt","data")
            with self.assertRaises(ValueError):
                package.unpack(folder/"bad.zip",folder/"safe")
            self.assertFalse((folder/"escape.txt").exists())
    def test_no_destructive_shell_edits(self):
        scripts = "\n".join(p.read_text(encoding="utf-8-sig") for p in (ROOT/"installer").iterdir()).lower()
        for s in ("stop-process","taskkill","rmdir /r","executionpolicy bypass","remove-appxpackage","set-executionpolicy"):
            self.assertNotIn(s,scripts)
        self.assertIn("uninstallstring",scripts)
        self.assertIn("confirm-defaultswitch",scripts)
        self.assertIn("requestexecutionlevel user",scripts)

class Gate(unittest.TestCase):
    def sample(self):
        # Synthetic boundary values exercise the evaluator only.
        return dict(installer_sha256="a"*64,scenario="test",
                    review={k:True for k in acceptance.REVIEWS},focus_trials=100,
                    first_frame_ms=[50]*100,input_ready_ms=[220]*100,
                    wrong_focus=0,double_actions=0,lost_windows=0,lost_files=0,
                    runs={k:[dict(login=k+str(i),scenario="test",errors=0,
                          workflow_ms=75 if k=="D" else 100,system_used_mib=800 if k=="D" else 1000,
                          system_cpu_s=85 if k=="D" else 100) for i in range(5)] for k in "ABCD"})
    def test_thresholds(self):
        acceptance.evaluate(self.sample(),"a"*64)
        for metric in acceptance.METRICS:
            d = self.sample()
            for item in d["runs"]["D"]:
                item[metric] += 1
            with self.assertRaises(ValueError):
                acceptance.evaluate(d,"a"*64)
    def test_missing_or_wrong_evidence(self):
        for field in ("focus_trials","lost_files","wrong_focus","lost_windows"):
            data=self.sample()
            data[field]=1
            with self.assertRaises(ValueError):
                acceptance.evaluate(data,"a"*64)
        with self.assertRaises(ValueError):
            acceptance.evaluate(self.sample(),"b"*64)
        d=self.sample()
        d["review"]["remove_from_settings"]=False
        with self.assertRaises(ValueError):
            acceptance.evaluate(d,"a"*64)
        d=self.sample()
        d["runs"]["D"][0]["login"]="A0"
        with self.assertRaises(ValueError):
            acceptance.evaluate(d,"a"*64)
