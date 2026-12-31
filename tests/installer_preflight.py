"""Compile the release .onInit guard into a no-payload Windows test executable.

Only the build number comes from a fixture. There is no production override.
The executable cannot start a Wing app, touch user settings, or install files.
"""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def main():
    nsis = os.environ.get("MAKENSIS") or shutil.which("makensis")
    if not nsis:
        raise RuntimeError("Unicode NSIS 3 required")
    nsi = (ROOT / "installer/Wing.nsi").read_text(encoding="utf-8-sig")
    # Stop at the very first line that would select an installation path.
    guard = nsi[:nsi.index('  StrCpy $INSTDIR "$LOCALAPPDATA')]
    query = r'  ReadRegStr $0 HKLM "SOFTWARE\Microsoft\Windows NT\CurrentVersion" "CurrentBuildNumber"'
    assert guard.count(query) == 1 and '"/CHECKCOMPAT"' in guard
    guard = guard.replace(query, '  ReadEnvStr $0 WING_FIXTURE_BUILD')
    fixture = guard + """
  SetErrorLevel 91
  Quit
FunctionEnd
Section
  SetErrorLevel 92
SectionEnd
"""
    with tempfile.TemporaryDirectory(prefix="wing-os-") as tmp:
        path = Path(tmp)
        files = path / "installer"
        files.mkdir()
        out = path / "out"
        out.mkdir()
        shutil.copyfile(ROOT / "LICENSE", path / "LICENSE")
        source = files / "fixture.nsi"
        source.write_text(fixture, encoding="utf8")
        subprocess.run([nsis, "/V1", "/INPUTCHARSET", "UTF8", str(source)], check=True, cwd=files)
        exe, = out.glob("*.exe")
        cases = [("", 1603), ("17134", 1150), ("17762", 1150), ("17763", 0),
                 ("18363", 0), ("19041", 0), ("19044", 0), ("19045", 0),
                 ("22000", 0), ("22631", 0), ("26100", 0)]
        for build, expected in cases:
            run = subprocess.run([str(exe), "/S", "/CHECKCOMPAT"], timeout=15,
                                 env=dict(os.environ, WING_FIXTURE_BUILD=build))
            if run.returncode != expected:
                raise RuntimeError(f"Build {build!r}: expected {expected}, got {run.returncode}")
            print(f"{build or 'unknown'} -> {expected}")
        # With normal arguments, an accepted build must reach path selection.
        for build in ("17763", "19045", "22631"):
            run = subprocess.run([str(exe), "/S"], timeout=15,
                                 env=dict(os.environ, WING_FIXTURE_BUILD=build))
            if run.returncode != 91:
                raise RuntimeError(f"Normal setup did not reach path selection on {build}")
        print("Passed OS preflight and normal path selection cases")


if __name__ == "__main__":
    main()
