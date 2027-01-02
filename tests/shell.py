"""Run the PowerShell tests in the form that ships, in every PowerShell of this PC.

Wing runs on Windows PowerShell 5.1. That version reads a script without a BOM through the system
codepage and saves a missing value as {}. PowerShell 7 does neither, so a pass there alone proves
little.
"""
import concurrent.futures
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TESTS = ("rollback", "session", "folder-rollback", "default-apps", "vicinae", "diet", "power",
         "maintenance", "task-manager", "handoff", "turn")


def shipped(target):
    """A copy with the byte order mark and the line ends that scripts/package.py writes."""
    for top in ("installer", "tests", "integrations", "profiles"):
        for file in (ROOT/top).rglob("*"):
            if not file.is_file() or "__pycache__" in file.parts:
                continue
            copy = target/file.relative_to(ROOT)
            copy.parent.mkdir(parents=True, exist_ok=True)
            if file.suffix == ".ps1":
                copy.write_text(file.read_text(encoding="utf-8-sig"), encoding="utf-8-sig", newline="\r\n")
            else:
                shutil.copyfile(file, copy)


def run(shell, folder, name):
    start = time.monotonic()
    try:
        done = subprocess.run([shell, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
                               "-File", f"tests/{name}.ps1"], cwd=folder, stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=300)
        code, output = done.returncode, done.stdout
    except subprocess.TimeoutExpired as late:
        code, output = "timeout", late.stdout or b""
    return code, output.decode("oem", "replace").strip(), time.monotonic()-start


def main():
    names = sys.argv[1:] or TESTS
    found = [(label, shutil.which(file)) for label, file in
             (("Windows PowerShell", "powershell.exe"), ("PowerShell 7", "pwsh.exe"))]
    shells = [(label, path) for label, path in found if path]
    if not shells or shells[0][0] != "Windows PowerShell":
        raise SystemExit("Windows PowerShell 5.1 is not on this PC")
    # The rollback probe starts a child in a nested apps folder. CreateProcessW
    # limits its working directory to MAX_PATH even when long file paths work.
    (ROOT / 'out').mkdir(exist_ok=True)
    base = Path(tempfile.mkdtemp(prefix='sh-', dir=ROOT / 'out'))
    failed = 0
    try:
        jobs = {}
        with concurrent.futures.ThreadPoolExecutor(min(6, os.cpu_count() or 2)) as pool:
            for number, (label, path) in enumerate(shells):
                folder = base/str(number)
                shipped(folder)
                for name in names:
                    jobs[label, name] = pool.submit(run, path, folder, name)
        for (label, name), job in jobs.items():
            code, output, seconds = job.result()
            failed += code != 0
            last = output.splitlines()[-1] if output else "no output"
            print(f"{'ok' if code == 0 else 'FAILED'} {label} {name} {seconds:.1f} s: {last if code == 0 else code}")
            if code != 0:
                print("\n".join("    "+line for line in output.splitlines()[-30:]))
    finally:
        shutil.rmtree(base, ignore_errors=True)
    if failed:
        raise SystemExit(f"{failed} of {len(jobs)} runs failed")
    print(f"Passed {len(jobs)} runs in {', '.join(label for label, _ in shells)}")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    main()
