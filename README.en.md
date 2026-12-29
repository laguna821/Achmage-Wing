# Achmage Wing

**[Download for Windows 11 x64 · v1.0.0](https://github.com/laguna821/Achmage-Wing/releases/download/v1.0.0/Achmage-Wing-Setup-1.0.0-x64.exe)** · [한국어](README.md) · [Field checks](docs/acceptance.md) · [Sources and licenses](THIRD-PARTY-NOTICES.md)

Choose which desktop features and file associations to enable during setup. Wing integrates with IeumOffice and Vicinae when installed separately. Remove an existing Wing installation first. This installer is unsigned. Check the download against SHA256SUMS on the [release page](https://github.com/laguna821/Achmage-Wing/releases/tag/v1.0.0).

**Win+F** expands the active tile to the work area and keeps the bar visible. The title-bar **Maximize** button fills that display and hides its bar. Press **Win+F** to return to tiling. **Win+Left / Right** keeps the current mode on the focused display. **Win+Up / Down** exchanges stacked workspaces, including expanded tiles. Exit app-controlled fullscreen video or games before swapping.

A quick **Alt+Tab** returns to the last app. Hold Alt to see one horizontal row per stacked display or one vertical column per side-by-side display. Each group keeps its own recent order. Hover at either arrow to cycle through an overflowing group. Use the arrow keys to move within or between groups. Choose Auto, Stacked or Side by side in Wing Desktop settings.

Click a window, press Enter or release Alt after navigating with the arrow keys to reveal it on its own display. Each display keeps its expansion mode and the existing column widths.

Drag a tile across displays to put it in its own column where you release the pointer. The destination's expansion mode takes precedence. An expanded window retains its mode on a tiled destination. Win+Left and Win+Right still reach the neighboring columns.

New tiled apps open beside the focused column at half the screen width or more. Expanded workspaces pass their current mode to the new app and back to a remaining tile on close. Dialogs, restored windows and explicit size rules keep their own behavior.

Win+F requests the final window size directly. Keep space for the bar works in covered mode too. If space reservation is disabled or the bar is always hidden, the work area may equal the panel. On normal exit and uninstall, Wing returns off-screen managed windows to their last assigned display when available.

Open the settings button on the Wing build of Smooth. Desktop, Files and apps, Capture and resources, and Startup and recovery share a 24-option catalog with the installer. Review changes before applying them. Smooth can restart when settings change. Use `aw settings` when the bar is disabled. All components ship together, with individual activation switches.

Smooth owns the taskbar. LeopardWM handles horizontal scrolling and vertical workspace swaps on stacked monitors. RustyFiles searches within its own UI and process using a persisted name index, live updates and NTFS journal catch-up. No Everything executable, service or IPC client is needed. Search a folder while the first index is building. Home searches ready roots. Select cloud roots in RustyFiles. Use `report !draft ext:pdf`, quoted phrases, `|` or wildcards. Explicit `content:` searches in folders can use Windows Search.

WinRust provides utilities and a dedicated capture entry point. Argus runs on demand. `aw doctor --objects` reports aggregate references without closing foreign handles. A count alone cannot establish a leak. Try `aw --help`, `aw plan find "report"`, `aw off` for the previous desktop or `aw rescue` for the Windows taskbar.

The installer targets the current user. It leaves Windows and the system shell in place. The optional setup step uses the visible Windows Default apps settings. Close documents and finish recording before removing Wing from **Settings → Apps → Installed apps**. If a file type still points to Wing, choose a replacement in Windows first. Removal checks ownership, restores startup and the previous taskbar, clears its index and removes listed files. Personal documents and some app preferences remain.

See [build commands](README.md#소스-빌드). A short path, x64 MSVC toolchain, Windows SDK with fxc, Rustup, Git, PowerShell 7, Python 3.11+ and Unicode NSIS 3 are required. No production release is created by building this source.

## File and launcher integration

With folder and file associations enabled, RustyFiles prefers an installed IeumOffice for its supported documents, spreadsheets, presentations, pictures and diagrams. When enabled, WinRust Notepad (Wing Notepad) handles TXT and LOG. IeumOffice retains MD and MARKDOWN. Wing Media Player handles MP4, MP3 and WAV. Without IeumOffice, the Wing text and picture viewers remain available. Explicit Open With actions keep the selected application. Wing can restore a missing WinRustText handler previously chosen for TXT or LOG when no other extension depends on it. Existing WinRust registrations are preserved. The installer offers automatic Windows default changes by default. Uncheck that option before saving to keep existing choices. [The script](installer/defaults-ui.ps1) works through the visible Default apps interface, checks the chooser and selected app, and verifies the resulting shell handler for each extension. Stop by switching away or dismissing the chooser. Use `aw defaults` to review and resume only the outstanding types. Run `aw status` for a read-only summary. Tested on Korean Windows 11 23H2. Use the manual buttons when the system UI differs.

Vicinae search uses the Wing Start menu links for the enabled file manager, notepad, calculator, photo viewer, media player, screenshot and process monitor. The optional Achmage voice map uses the same links. Turning Wing off or uninstalling restores owned entries and preserves later edits. Protected system screens and explicit system executable paths retain their Windows behavior.
