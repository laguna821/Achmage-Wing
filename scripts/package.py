"""Assemble a local Windows x64 build. This script cannot install, publish or create tags."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import sys
import urllib.request
import uuid
import zipfile

from source import ROOT, LOCK, CACHE, EXCLUDED_TESTS, checkout

OUT = ROOT / "out"
PAYLOAD = OUT / "payload"
VERSION = LOCK["version"]
EXE = f"Achmage-Wing-Setup-{VERSION}-x64.exe"
BINARIES = {
    "LeopardWM": {"leopardwm": "wm/leopardwm", "leopardwm-watchdog": "wm/leopardwm-watchdog",
                  "lwm": "wm/lwm", "leopardwm-cli": "wm/leopardwm-cli"},
    "smooth": {"smooth": "bar/smooth"},
    "WinRust": {"wintools": "apps/wintools", "photoview": "apps/photoview", "topbar": "capture/wing-capture"},
    "rustyfiles": {"rustyfiles": "files/rustyfiles"},
}
CRATES = {
    "LeopardWM": ["-p", "leopardwm-daemon", "-p", "leopardwm-cli", "-p", "leopardwm-watchdog"],
    "smooth": ["-p", "smooth-shell"],
    "WinRust": ["-p", "wintools", "-p", "photoview", "-p", "topbar"],
    "rustyfiles": ["-p", "rf-app", "--bin", "rustyfiles"],
}
def digest(file):
    with open(file, "rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()

def download(name):
    item = LOCK["downloads"][name]
    directory = ROOT / ".cache"
    directory.mkdir(exist_ok=True)
    path = directory / item["url"].split("/")[-1]
    if not path.is_file():
        tmp = path.with_name(path.name + "." + uuid.uuid4().hex + ".tmp")
        with urllib.request.urlopen(item["url"], timeout=180) as r, tmp.open("xb") as f:
            if not r.url.startswith("https://"):
                raise ValueError("Untrusted download transport")
            shutil.copyfileobj(r, f)
        if digest(tmp) != item["sha256"]:
            raise ValueError("SHA-256 mismatch for " + name)
        tmp.replace(path)
    if digest(path) != item["sha256"]:
        raise ValueError("Invalid cached artifact for " + name)
    print(name, item["sha256"], flush=True)
    return path

def safe_relative(path):
    s = path.as_posix()
    if (not s or path.is_absolute() or any(t in s for t in ('"', '$', ':', '*', '?', '\n', '\r'))
            or any(p in ('', '..', '.') or p.endswith((' ', '.')) for p in s.split('/'))):
        raise ValueError("Unsafe package member " + repr(s))
    return s.replace("/", "\\")

def unpack(archive, dest):
    with zipfile.ZipFile(archive) as z:
        seen = set()
        for entry in z.infolist():
            rel = Path(entry.filename.replace("\\", "/"))
            key = safe_relative(rel).casefold()
            if key in seen or (entry.external_attr >> 16) & 0o170000 == 0o120000:
                raise ValueError("Non-unique or symlinked archive member")
            seen.add(key)
            path = dest / rel
            if entry.is_dir():
                path.mkdir(parents=True, exist_ok=True)
            else:
                path.parent.mkdir(parents=True, exist_ok=True)
                with z.open(entry) as source, path.open("xb") as f:
                    shutil.copyfileobj(source, f)

def manifest(payload, output):
    files, dirs = [], []
    seen = set()
    for p in sorted(payload.rglob("*")):
        if (p.is_symlink() or getattr(p.stat(), "st_file_attributes", 0) & 0x400
                or not p.resolve().is_relative_to(payload.resolve())):
            raise ValueError("Links are not allowed")
        name = safe_relative(p.relative_to(payload))
        if name.casefold() in seen:
            raise ValueError("Duplicate install path")
        seen.add(name.casefold())
        (dirs if p.is_dir() else files).append(name)
    if not files:
        raise ValueError("Empty installation")
    commands = [f'Delete "$INSTDIR\\{name}"' for name in files]
    commands += [f'RMDir "$INSTDIR\\{name}"' for name in reversed(dirs)]
    output.write_text("\n".join(commands)+"\n", encoding="utf-8-sig")
    return len(files)

def compile_setup(root):
    compiler = os.environ.get("MAKENSIS") or shutil.which("makensis")
    if not compiler:
        raise RuntimeError("Set MAKENSIS to the NSIS 3 Unicode compiler")
    nsi = root / "installer" / "Wing.nsi"
    count = manifest(root / "out/payload", root / "out/remove.nsh")
    subprocess.run([compiler, "/V2", "/INPUTCHARSET", "UTF8", "/DVERSION="+VERSION,
                    str(nsi)], check=True, cwd=nsi.parent)
    setup = root / "out" / EXE
    if not setup.is_file() or setup.stat().st_size == 0:
        raise RuntimeError("Installer missing")
    print("Manifest entries", count, "installer bytes", setup.stat().st_size)
    return setup

def fixture():
    # Compile only. A fixture never has an installable product payload or a release path.
    root = OUT / ("nsis-syntax-" + uuid.uuid4().hex)
    (root / "installer").mkdir(parents=True)
    shutil.copyfile(ROOT / "installer/Wing.nsi", root / "installer/Wing.nsi")
    shutil.copyfile(ROOT / "LICENSE", root / "LICENSE")
    sample = root / "out/payload/test/하위 경로"
    sample.mkdir(parents=True)
    (sample / "sample.txt").write_text("Compile test", encoding="utf8")
    compile_setup(root)

def build():
    paths = {name: checkout(name) for name in LOCK["sources"]}
    artifacts = {name: download(name) for name in LOCK["downloads"]}
    if PAYLOAD.exists():
        raise RuntimeError("Use a fresh out/payload folder. Existing files are never purged.")
    target = ROOT / "target" / "wing-package"
    env = {**os.environ, "RUSTUP_TOOLCHAIN": LOCK["rust"] + "-x86_64-pc-windows-msvc",
           "CARGO_NET_GIT_FETCH_WITH_CLI": "true", "CARGO_TARGET_DIR": str(target)}
    def cargo(repo, *args):
        subprocess.run(["cargo", *args], cwd=repo, env=env, check=True)
    cargo(ROOT, "test", "--locked")
    # Launchers and the taskbar must load on a clean Windows 10 installation
    # without requiring a machine-wide Visual C++ redistributable install.
    triple = "x86_64-pc-windows-msvc"
    def standalone(repo, *args):
        local = dict(env, RUSTFLAGS="-Ctarget-feature=+crt-static")
        subprocess.run(["cargo", "build", "--release", "--locked", "--target", triple, *args],
                       cwd=repo, env=local, check=True)
    standalone(ROOT)
    for name, args in CRATES.items():
        if name == "smooth":
            # Match the target and CRT flags used for the taskbar itself.
            subprocess.run(["cargo", "test", "--release", "--locked", "--target", triple,
                            "-p", "smooth-platform", "--lib", "wing_capture_owns_exact_enabled_chords_only"],
                           cwd=paths[name], env=dict(env, RUSTFLAGS="-Ctarget-feature=+crt-static"), check=True)
            standalone(paths[name], *args)
            continue
        if name == "WinRust":
            # Exercise the actual patched programs, including the native edit control
            # and the per-process test events. Do not run unrelated desktop tests.
            cargo(paths[name], "test", "--release", "--locked", "-p", "winrust-common", "--lib",
                  "periods_in_grouped_decimal_comma_numbers")
            cargo(paths[name], "test", "--release", "--locked", "-p", "wintools", "--bin", "wintools",
                  "--", "--test-threads=1", "closing_after_a_truncated_header_preserves_the_draft",
                  "partial_restore_keeps_drafts_from_damaged_rows", "only_complete_records_can_supply_a_save_path",
                  "missing_manifest_or_complete_row_truncation_keeps_unlisted_drafts",
                  "a_kept_vertical_font_uses_its_horizontal_face", "fullwidth_math_keeps_operands_and_operators")
            cargo(paths[name], "test", "--release", "--locked", "-p", "topbar", "--bin", "topbar",
                  "--", "--test-threads=1", "wing_capture::tests::")
        if name == "rustyfiles":
            cargo(paths[name], "test", "--locked", "-p", "rf-win", "--lib", "wing_")
        cargo(paths[name], "build", "--release", "--locked", *args)
    # link.exe canonicalizes even a substituted drive. Use a short, isolated
    # output path and build both embedded Task Manager helpers before the UI.
    with tempfile.TemporaryDirectory(prefix="wing-argus-") as tmp:
        env["CARGO_TARGET_DIR"] = tmp
        env["CARGO_TARGET_X86_64_PC_WINDOWS_MSVC_LINKER"] = "link.exe"
        cargo(paths["Argus"], "build", "--release", "--locked", "-p", "argus-service", "--bins")
        cargo(paths["Argus"], "build", "--release", "--locked", "-p", "argus", "--bin", "argus")
        artifacts["Argus"] = Path(tmp) / "release" / "argus.exe"
        assemble(target/triple/"release", target/"release", artifacts)

def copy(src, rel):
    dest = PAYLOAD / rel
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.exists() or not src.is_file():
        raise RuntimeError("Missing or duplicate payload "+str(src))
    shutil.copyfile(src, dest)

def build_setup_helper(payload):
    """Bind the two maintenance images to this package before inventory generation."""
    compiler = Path(os.environ["SystemRoot"]) / "Microsoft.NET/Framework64/v4.0.30319/csc.exe"
    if not compiler.is_file():
        raise RuntimeError("Windows .NET Framework x64 compiler not found")
    template = (ROOT / "integrations/WingSetup.cs").read_text(encoding="utf-8-sig")
    if len(VERSION.split(".")) != 3 or not all(v.isdecimal() for v in VERSION.split(".")):
        raise RuntimeError("Expected numeric Wing version")
    code = (template.replace("@VERSION@", VERSION)
            .replace("@KEEPER_SHA256@", digest(payload / "wing-keeper.exe"))
            .replace("@ARGUS_SHA256@", digest(payload / "apps/Argus.exe")))
    with tempfile.TemporaryDirectory(prefix="wing-setup-") as temp:
        src = Path(temp) / "WingSetup.cs"
        src.write_text(code, encoding="utf-8-sig")
        subprocess.run([str(compiler), "/nologo", "/target:winexe", "/platform:x64",
                        "/optimize+", "/warnaserror+", "/reference:System.ServiceProcess.dll", "/reference:Microsoft.CSharp.dll", "/out:" + str(payload / "wing-setup.exe"),
                        str(src)], check=True)

def build_checker(payload):
    # Embed the exact payload digest, including the per-build broker. The checker is
    # produced last and is not part of its own (otherwise circular) input.
    compiler=Path(os.environ["SystemRoot"])/"Microsoft.NET/Framework64/v4.0.30319/csc.exe"
    source=ROOT/"integrations"
    with tempfile.TemporaryDirectory(prefix="wing-check-") as temp:
        inputs=Path(temp)/"imports.json"
        subprocess.run([sys.executable,"-B",str(ROOT/"scripts/imports.py"),str(payload),str(inputs)],check=True)
        code,manifest=Path(temp)/"WingCheck.cs",Path(temp)/"WingCheck.manifest"
        code.write_text((source/"WingCheck.cs").read_text(encoding="utf8").replace("@VERSION@",VERSION).replace(
            "@INVENTORY@",digest(payload/"inventory.json")),encoding="utf-8-sig")
        manifest.write_text((source/"WingCheck.manifest").read_text(encoding="utf8").replace("@VERSION@",VERSION),encoding="utf8")
        subprocess.run([str(compiler),"/nologo","/platform:x64","/target:winexe","/optimize+",
            "/warnaserror+","/codepage:65001","/r:System.Windows.Forms.dll","/r:System.Drawing.dll",
            "/r:System.Web.Extensions.dll","/r:System.ServiceProcess.dll","/resource:"+str(inputs)+",WingImports",
            "/resource:"+str(payload/"features.json")+",WingFeatures","/win32manifest:"+str(manifest),"/out:"+str(payload/"WingCheck.exe"),
            str(code),str(source/"WingPlatform.cs")],check=True)

def assemble(launcher, components, artifacts):
    PAYLOAD.mkdir(parents=True, exist_ok=False)
    copy(launcher/"aw.exe", "aw.exe")
    copy(launcher/"wing-open.exe", "wing-session.exe")
    copy(launcher/"wing-keeper.exe","wing-keeper.exe")
    for app in ("Files", "Search", "Notepad", "Calculator", "PhotoView", "Media Player", "Capture", "Argus"):
        copy(launcher/"wing-open.exe", f"launchers/Wing {app}.exe")
    for project, binaries in BINARIES.items():
        directory = components.parent/"x86_64-pc-windows-msvc"/components.name if project in ("LeopardWM", "smooth") else components
        for src, dst in binaries.items():
            copy(directory/(src+".exe"), dst+".exe")
    copy(artifacts["Argus"], "apps/Argus.exe")
    build_setup_helper(PAYLOAD)
    copy(ROOT/"integrations/Objects.cs", "Objects.cs")
    copy(ROOT/"installer/features.json", "features.json")
    for file in (ROOT/"installer").glob("*.ps1"):
        # Windows PowerShell 5.1 reads scripts without a BOM through the system codepage.
        (PAYLOAD/file.name).write_text(file.read_text(encoding="utf-8-sig"),encoding="utf-8-sig",newline="\r\n")
    for category in ("profiles", "licenses"):
        for file in (ROOT/category).iterdir():
            copy(file, file.relative_to(ROOT))
    for file in ("wing.lock.json", "LICENSE", "THIRD-PARTY-NOTICES.md"):
        copy(ROOT/file, file)
    copy(CACHE/"rustyfiles/THIRD-PARTY-NOTICES.md", "licenses/rustyfiles-dependencies.md")
    (PAYLOAD/"inventory.json").write_text(json.dumps({
        p.relative_to(PAYLOAD).as_posix():digest(p)
        for p in sorted(PAYLOAD.rglob("*")) if p.is_file()
    }, indent=2), encoding="utf8")
    build_checker(PAYLOAD)
    installer = compile_setup(ROOT)
    (OUT/"SHA256SUMS").write_text(f"{digest(installer)}  {installer.name}\n", encoding="ascii")

def archive_sources():
    # Patch files, build scripts and license texts travel with exact pristine component sources.
    if subprocess.check_output(["git","status","--porcelain"], cwd=ROOT):
        raise RuntimeError("Source export requires a clean checkout")
    dest = OUT / "source"
    dest.mkdir(parents=True, exist_ok=False)
    for name, item in LOCK["sources"].items():
        path = checkout(name)
        excluded = EXCLUDED_TESTS.get(name, ())
        archive = dest / (name + ".zip")
        subprocess.run(["git", "archive", "--format=zip", "--prefix="+name+"/",
                        "-o", str(archive), item["commit"], "--", ".",
                        *[":(exclude)"+f for f in excluded]], cwd=path, check=True)
        with zipfile.ZipFile(archive) as z:
            if any(name + "/" + f in z.namelist() for f in excluded):
                raise RuntimeError("Excluded test fixture in source archive")
    subprocess.run(["git","archive","--format=zip","--prefix=Achmage-Wing/",
                    "-o",str(dest/"Achmage-Wing.zip"),"HEAD"],cwd=ROOT,check=True)
    (dest/"SHA256SUMS").write_text("".join(
        f"{digest(p)}  {p.name}\n" for p in sorted(dest.glob("*.zip"))),encoding="ascii")

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["build","downloads","check-installer","source"])
    cmd = parser.parse_args().action
    if cmd == "downloads":
        for key in LOCK["downloads"]:
            download(key)
    elif cmd == "check-installer":
        fixture()
    elif cmd == "source":
        archive_sources()
    elif sys.platform == "win32":
        build()
    else:
        raise SystemExit("Windows x64 is required")
