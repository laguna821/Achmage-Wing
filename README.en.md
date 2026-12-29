# Achmage Wing

Development sources for Windows 11 x64. **1.0.0-dev.1 is under integration testing.** [한국어](README.md) · [Release checks](docs/acceptance.md) · [Sources and licenses](THIRD-PARTY-NOTICES.md)

Open the settings button on the Wing build of Smooth. Desktop, Files and apps, Capture and resources, and Startup and recovery share a 24-option catalog with the installer. Review changes before applying them. Smooth can restart when settings change. Use `aw settings` when the bar is disabled. All components ship together, with individual activation switches.

Smooth owns the taskbar. LeopardWM handles horizontal scrolling and vertical workspace swaps on stacked monitors. RustyFiles searches within its own UI and process using a persisted name index, live updates and NTFS journal catch-up. No Everything executable, service or IPC client is needed. Search a folder while the first index is building. Home searches ready roots. Select cloud roots in RustyFiles. Use `report !draft ext:pdf`, quoted phrases, `|` or wildcards. Explicit `content:` searches in folders can use Windows Search.

WinRust provides utilities and a dedicated capture entry point. Argus runs on demand. `aw doctor --objects` reports aggregate references without closing foreign handles. A count alone cannot establish a leak. Try `aw --help`, `aw plan find "report"`, `aw off` for the previous desktop or `aw rescue` for the Windows taskbar.

The installer targets the current user. It leaves Windows and the system shell in place. Default app changes require Windows confirmation. Close documents and finish recording before removing Wing from **Settings → Apps → Installed apps**. If a file type still points to Wing, choose a replacement in Windows first. Removal checks ownership, restores startup and the previous taskbar, clears its index and removes listed files. Personal documents and some app preferences remain.

See [build commands](README.md#소스-빌드). A short path, x64 MSVC toolchain, Windows SDK with fxc, Rustup, Git, PowerShell 7, Python 3.11+ and Unicode NSIS 3 are required. No production release is created by building this source.
