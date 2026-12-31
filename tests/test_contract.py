import hashlib
import json
from pathlib import Path
import re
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
    def test_windows_10_setup_and_upgrade(self):
        setup = (ROOT / "installer/Wing.nsi").read_text(encoding="utf-8-sig")
        init = setup.split("Function .onInit", 1)[1].split("FunctionEnd", 1)[0]
        self.assertIn("${IsNativeAMD64}", init)
        self.assertIn("$0 < 17763", init)
        self.assertNotIn("22000", init)
        self.assertNotIn("WING_FIXTURE_BUILD", setup)
        self.assertIn('MessageBox MB_OK|MB_ICONSTOP', setup)
        self.assertNotIn('Abort "', init)
        self.assertLess(init.index('"/CHECKCOMPAT"'), init.index('ReadRegStr $0 HKCU'))
        # Every older version can be replaced. A list of them would stop the next upgrade.
        self.assertIn('${VersionCompare} "$1" "${VERSION}" $2', init)
        self.assertNotRegex(init, r'OldVersion" ?(?:!=|==) ?"\d')
        self.assertIn('VIProductVersion "' + package.VERSION + '.0"', setup)
        self.assertIn('!define VERSION "' + package.VERSION + '"', setup)

    def test_setup_steps_exist_in_both_programs(self):
        setup = (ROOT / "installer/Wing.nsi").read_text(encoding="utf-8-sig")
        core = (ROOT / "core/main.rs").read_text(encoding="utf8")
        script = (ROOT / "installer/wing.ps1").read_text(encoding="utf-8-sig")
        steps = set(re.findall(r'WingRun "[^"]+" "([a-z]+)"', setup))
        self.assertEqual(steps, {"stage", "recover", "unregister", "start", "finish", "retire"})
        modes = {mode.split()[0] for mode in re.findall(r'StrCpy \$Mode "([^"]+)"', setup)}
        self.assertEqual(modes, {"install", "configure", "unregister"})
        command = re.search(r"matches!\(\s*op,([^)]+)\) && a\.len\(\) == 1\)", core)[1]
        action = re.search(r"ValidateSet\(([^)]+)\)\]\[string\]\$Action", script)[1]
        for step in steps | modes:
            self.assertIn(f'"{step}"', command)
            self.assertIn(f"'{step}'", action)

    def test_setup_says_what_it_does_in_both_languages(self):
        setup = (ROOT / "installer/Wing.nsi").read_text(encoding="utf-8-sig")
        texts = {}
        for name, language, text in re.findall(r'^LangString (\w+) \$\{LANG_(\w+)\} "(.*)"$', setup, re.M):
            texts.setdefault(name, {})[language] = text
        self.assertGreater(len(texts), 20)
        for name, languages in texts.items():
            with self.subTest(text=name):
                self.assertEqual(set(languages), {"KOREAN", "ENGLISH"})
                used = [sorted(re.findall(r"\$\{?[A-Za-z0-9_]+", text)) for text in languages.values()]
                self.assertEqual(*used)
                self.assertIn("$(" + name + ")", setup)
        # Everything that setup changes outside its own folder is on the first page.
        for word in ("관리자 승인", "앱 선택 창", "Argus", "검색 서비스"):
            self.assertIn(word, texts["WelcomeText"]["KOREAN"])

    def test_shell_launch_does_not_create_a_console(self):
        setup = (ROOT/"installer/Wing.nsi").read_text(encoding="utf8")
        manager = (ROOT/"installer/wing.ps1").read_text(encoding="utf8")
        patch = (ROOT/"patches/smooth.patch").read_text(encoding="utf8")
        self.assertIn('+#![windows_subsystem = "windows"]', patch)
        self.assertIn(".creation_flags(0x08000000).spawn()", patch)
        for action in ("settings", "rescue", "start", "repair", "defaults"):
            self.assertIn(r'"$INSTDIR\wing-session.exe" "' + action + '"', setup)
        session = (ROOT/"installer/session.ps1").read_text(encoding="utf8")
        self.assertIn("Set-RunValue 'AchmageWing' (Get-WingLoginCommand)", session)
        self.assertIn("wing-session.exe", session)
        self.assertNotIn("Stop-Session $false $true", session)
        self.assertIn('Keys.Ready.', session)
        self.assertIn('Smooth.Keys.', session)
        self.assertIn('WingCheck.exe', setup)
        self.assertNotIn('windows_subsystem = "windows"', (ROOT/"core/main.rs").read_text(encoding="utf8"))

    def test_check_tool_belongs_to_its_package(self):
        pack = (ROOT/"scripts/package.py").read_text(encoding="utf8")
        self.assertIn('payload/"features.json")+",WingFeatures"', pack)
        for name in ("WingCheck.cs", "WingPlatform.cs", "WingCheck.manifest"):
            with self.subTest(file=name):
                text = (ROOT/"integrations"/name).read_text(encoding="utf8")
                self.assertNotRegex(text, r"\b1\.\d+\.\d+")
        check = (ROOT/"integrations/WingCheck.cs").read_text(encoding="utf8")
        self.assertIn(r'Path.Combine(Local,@"Programs\IeumOffice\IeumOffice.exe")', check)
        self.assertNotRegex(check, r'"[a-z0-9]+(?: [a-z0-9]+){2,}"\.Split')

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
        self.assertEqual(package.LOCK["downloads"], {})
        argus = (ROOT/"patches/Argus.patch").read_text(encoding="utf8")
        self.assertIn("ram-guard.json", argus)
        self.assertIn("self.wing_memory(false, cx)", argus)
        self.assertIn("self.wing_memory(true, cx)", argus)
        self.assertIn("Wing 메모리 분석", argus)
        pack = (ROOT/"scripts/package.py").read_text(encoding="utf8")
        self.assertLess(pack.index('"argus-service", "--bins"'), pack.index('"argus", "--bin", "argus"'))
        targets = [ROOT/"core/main.rs", ROOT/"scripts/package.py", *list((ROOT/"installer").iterdir())]
        for path in targets:
            self.assertNotRegex(path.read_text(encoding="utf-8-sig").lower(), r"everything\.(?:exe|dll)|everything_query|runtime[/\\]pwsh")
        self.assertIn('wing-keeper.exe', (ROOT/"scripts/package.py").read_text(encoding="utf8"))
        self.assertIn('wing_server::serve(ipc_tx.clone())', (ROOT/"patches/rustyfiles.patch").read_text(encoding="utf8"))
        self.assertIn('wing_options::search_files', (ROOT/"patches/smooth.patch").read_text(encoding="utf8"))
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
    def test_no_window_search_and_upgrade(self):
        patch=(ROOT/"patches/rustyfiles.patch").read_text(encoding="utf8")
        self.assertIn("!no_window && cx.global::<settings::Settings>().directlook_enabled", patch)
        self.assertIn("!any_main_window(cx) && cx.windows().is_empty()", patch)
        self.assertIn("crate::quit_when_idle(cx)", patch)
        self.assertIn("w.tab_showing(&target,cx)",patch)
        index=(ROOT/"core/index.rs").read_text(encoding="utf8")
        self.assertIn('::wing-retire-idle',index)
        self.assertIn('SetHandleInformation(handle, 1, 0)',index)
        self.assertIn('.stdout(std::process::Stdio::null())',index)
        installer=(ROOT/"installer/Wing.nsi").read_text(encoding="utf8")
        self.assertIn('1.0.0-dev.1',installer)
        self.assertIn('/DEFERMAINTENANCE',installer)
        self.assertIn('".wing-backup',installer.replace('$INSTDIR',''))
    def test_user_search_has_no_admin_dependency(self):
        health=(ROOT/"core/health.rs").read_text(encoding="utf8")
        self.assertIn('search_apply(root, home, false)',health)
        self.assertIn('search_apply(root, home, true)',health)
        self.assertIn('p.session == session',health)
        self.assertIn('if !machine {',health)
        self.assertIn('if machine {',health)
        self.assertNotIn('TerminateProcess',health)
        self.assertNotIn('DUPLICATE_CLOSE_SOURCE',health)
        self.assertIn('explorer-trend.json',health)
        self.assertIn('login-samples.json',health)
        self.assertIn('if !home.join("maintenance.paused").exists()',health)
        self.assertNotIn('RunAs',health)
    def test_compatibility_repair_is_separate_from_search(self):
        health=(ROOT/"core/health.rs").read_text(encoding="utf8")
        keeper=(ROOT/"core/keeper.rs").read_text(encoding="utf8")
        module=(ROOT/"installer/maintenance.ps1").read_text(encoding="utf-8-sig")
        shell=(ROOT/"installer/wing.ps1").read_text(encoding="utf-8-sig")
        self.assertIn("'finish-pca' {Install-WingKeeper;return}",shell)
        only=module.split("function Install-WingKeeper {",1)[1].split("function Restore-WingMaintenance",1)[0]
        self.assertNotIn("__reduce",only)
        self.assertNotIn("pause",only)
        self.assertIn("needs-permission",health)
        self.assertIn("refs.exclusive >= 2000",keeper)
        self.assertIn("update_mark(&processes()?) != mark",keeper)
        self.assertNotIn("unwrap_or_default()",keeper.split("let new_pid =",1)[1].split("fn action(",1)[0])

    def test_automatic_retirement_is_scoped_to_known_hosts(self):
        guard=(ROOT/"core/retire.rs").read_text(encoding="utf8")
        self.assertIn("Some(native_tray)",guard)
        self.assertIn("item.bRestartable != 0",guard)
        self.assertIn("item.ApplicationType != RmExplorer",guard)
        self.assertIn("RmShutdown(session.0, 0, None)",guard)
        self.assertIn("result == Some(ERROR_FAIL_SHUTDOWN)",guard)
        self.assertIn("verify(s, exact.0).is_some()",guard)
        self.assertIn("!r.self_only",guard)
        self.assertIn("login(h)? != login(GetCurrentProcess())?",guard)
        self.assertEqual(guard.count("TerminateProcess("),1)
        for operation in ["RmForceShutdown", "DUPLICATE_CLOSE_SOURCE", "env::args", "taskkill", "Command::new", "fs::read"]:
            self.assertNotIn(operation, guard)
        self.assertIn("guard.tick(|| false)", guard)
        self.assertIn("guard.tick(|| idle() && enabled())",(ROOT/"core/health.rs").read_text(encoding="utf8"))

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
        for app in ("Files", "Search", "Notepad", "Calculator", "PhotoView", "Media Player", "Capture", "Argus"):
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
        # IeumOffice installs for every user or for one, and Windows links to these separately.
        self.assertIn("registeredApp{scope}=IeumOffice", page)
        self.assertIn('("LOCALAPPDATA", "Programs", "User")', page)
        self.assertIn('Act::Wing("defaults",0)', page)
        router = (ROOT / "patches/rustyfiles.patch").read_text(encoding="utf8")
        self.assertIn('office_installation()', router)
        self.assertIn(r'("LOCALAPPDATA", r"Programs\IeumOffice\IeumOffice.exe")', router)

    def test_file_types_come_from_one_list(self):
        rows = json.loads((ROOT / "installer/features.json").read_text(encoding="utf8"))
        types = {row["key"]: row["extensions"] for row in rows if "extensions" in row}
        # Each of these was opened in the bundled app. OGG, Opus, WebM and AVIF were not playable.
        self.assertEqual(types, {
            "note": "txt log ini cfg md".split(),
            "photo": "jpg jpeg jfif png bmp gif tif tiff webp".split(),
            "media": "mp3 wav wma m4a aac flac mp4 m4v mkv avi wmv mov 3gp".split()})
        self.assertIn('catalog()[index]["extensions"]',
                      (ROOT / "integrations/smooth-pages.rs").read_text(encoding="utf8"))
        self.assertIn('root.join("features.json")',
                      (ROOT / "patches/rustyfiles.patch").read_text(encoding="utf8"))
        for name in ("wing.ps1", "settings.ps1", "defaults-ui.ps1"):
            script = (ROOT / "installer" / name).read_text(encoding="utf-8-sig")
            self.assertNotRegex(script, r"'\.?(?:mkv|flac|jfif|tiff)'")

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
        self.assertIn("requestexecutionlevel user",scripts)
        # Windows alone records the choice of a default app. Wing reads it.
        choices = [line for line in scripts.splitlines() if "userchoice" in line]
        self.assertTrue(choices)
        for line in choices:
            self.assertNotRegex(line, r"set-item|new-item|remove-item|createsubkey|deletevalue|deletesubkey|setvalue|reg(?:\.exe)? add")
        self.assertIn("$options.defaults -eq 'auto'",scripts)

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
