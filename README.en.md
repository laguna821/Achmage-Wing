# Achmage Wing

**[Download for Windows 10 and 11 x64 · v1.5.0](https://github.com/laguna821/Achmage-Wing/releases/download/v1.5.0/Achmage-Wing-Setup-1.5.0-x64.exe)** · [한국어](README.md) · [Field checks](docs/acceptance.md) · [Sources and licenses](THIRD-PARTY-NOTICES.md)

Choose which desktop features and file associations to enable during setup. Wing integrates with IeumOffice and Vicinae when installed separately. The 1.5.0 installer accepts upgrades from 1.0.0-dev.1, 1.0.0, 1.1.0, 1.1.1, 1.1.2, 1.1.3, 1.2.0, 1.3.0 and 1.4.0. This installer is unsigned. Check the download against SHA256SUMS on the [release page](https://github.com/laguna821/Achmage-Wing/releases/tag/v1.5.0).

## Windows 10 setup

The x64 installer supports Windows 10 1809 (17763) and later. Use Windows 10 22H2 (19045) or Windows 11 x64 for the full suite including Argus. Open setup normally and choose **Install and start**. System integrations share one elevation request for the same account. 32-bit Windows and ARM64 are unsupported.

Leave the mouse and keyboard alone while Wing sets the default apps. Windows 10 shows its own app chooser once for each file type, about a second each. Windows 11 uses the search in Settings. Some builds, policies or confirmation dialogs may require user action. Run the installer with `/S /CHECKCOMPAT` to check only the OS and CPU without installing. Exit codes are 0 for supported, 1150 for an older build, 1633 for a different architecture and 1603 for an unknown build.

Open **Wing Check** (`aw check`) for diagnostics or **Repair Wing** (`aw repair`) to repair startup and registrations. The bar, window manager and shortcut worker start independently. Recovery is limited to three attempts in ten minutes and stops on `aw off` or removal. Rerun setup for damaged binaries. Use `aw finish` to retry declined system integration.

**Win+F** expands the active tile to the work area and keeps the bar visible. The title-bar **Maximize** button fills that display and hides its bar. Press **Win+F** to return to tiling. **Win+Left / Right** keeps the current mode on the focused display. **Win+Up / Down** exchanges stacked workspaces, including expanded tiles. Exit app-controlled fullscreen video or games before swapping.

A quick **Alt+Tab** returns to the last app. Hold Alt to see one horizontal row per stacked display or one vertical column per side-by-side display. Each group keeps its own recent order. Hover at either arrow to cycle through an overflowing group. Use the arrow keys to move within or between groups. Choose Auto, Stacked or Side by side in Wing Desktop settings.

Click a window, press Enter or release Alt after navigating with the arrow keys to reveal it on its own display. Each display keeps its expansion mode and the existing column widths.

Drag a tile across displays to put it in its own column where you release the pointer. The destination's expansion mode takes precedence. An expanded window retains its mode on a tiled destination. Win+Left and Win+Right still reach the neighboring columns.

New tiled apps open beside the focused column at half the screen width or more. Expanded workspaces pass their current mode to the new app and back to a remaining tile on close. Dialogs, restored windows and explicit size rules keep their own behavior.

Win+F requests the final window size directly. Keep space for the bar works in covered mode too. If space reservation is disabled or the bar is always hidden, the work area may equal the panel. On normal exit and uninstall, Wing returns off-screen managed windows to their last assigned display when available.

Open the settings button on the Wing build of Smooth. Desktop, Files and apps, Capture and resources, and Startup and recovery share a 24-option catalog with the installer. Review changes before applying them. Smooth can restart when settings change. Use `aw settings` when the bar is disabled. All components ship together, with individual activation switches.

Smooth owns the taskbar. LeopardWM handles horizontal scrolling and vertical workspace swaps on stacked monitors. RustyFiles searches within its own UI and process using a persisted name index, live updates and NTFS journal catch-up. No Everything executable, service or IPC client is needed. Search a folder while the first index is building. Home searches ready roots. Select cloud roots in RustyFiles. Use `report !draft ext:pdf`, quoted phrases, `|` or wildcards. Explicit `content:` searches in folders can use Windows Search.

WinRust provides utilities and a dedicated capture entry point. The Argus window opens on demand. The optional system integration installs an Argus service. `aw doctor --objects` reports aggregate references without closing foreign handles. A count alone cannot establish a leak. Try `aw --help`, `aw plan find "report"`, `aw off` for the previous desktop or `aw rescue` for the Windows taskbar.

When Files and associations are enabled, Wing checks for stale Explorer COM hosts in the same logon. It excludes the current desktop, visible or unfamiliar windows, children and active file operations. Folder hosts must be at least 30 minutes old, idle for two minutes and have at least 128 self-only process handles. Obsolete desktop helpers must predate the shell, be at least one day old, idle for five minutes and have at least 20,000 such handles. After a minute without input, Wing asks Restart Manager to close one verified helper. Only after a failed shutdown and another identity and activity check can Wing force that isolated host to exit. Hidden extensions may lose work. Pause automatic maintenance in the dashboard to disable this behavior. The read-only commands never close a process.

Use `aw finish-pca` for compatibility service recovery alone. This does not change either search service. The helper checks the same service instance, exclusive and excess references, installation activity, update coordinator activity and the result of recovery. It leaves the compatibility service enabled.

Wing 1.5.0 combines the selected Argus and maintenance setup in one administrator prompt. After checking a real file in RustyFiles, it disables Windows Search and the existing Everything service system-wide and removes the current user's Everything startup entry. This can affect classic Outlook and Windows content search. Use `aw optimize user` to close only the current session’s Everything app and suspend its login entry without admin rights. Use `aw restore search` to restore the previous settings and `aw finish` to retry. Use `aw dashboard`, `aw health`, `aw optimize` and `aw benchmark` to monitor resources, check recovery conditions and collect a 150-second sample.

The desktop installer targets the current user. It leaves Windows and the system shell in place. The optional setup step uses the visible Windows Default apps settings. Close documents and finish recording before removing Wing from **Settings → Apps → Installed apps**. File types that Wing changed return to their earlier apps. Removal checks ownership, restores startup and the previous taskbar, clears its index and removes listed files. Personal documents and some app preferences remain.

See [build commands](README.md#소스-빌드). A short path, x64 MSVC toolchain, Windows SDK with fxc, Rustup, Git, Python 3.11+ and Unicode NSIS 3 are required. `python -B tests/shell.py` checks the setup scripts on Windows PowerShell 5.1, which runs them on a user's PC, and again on PowerShell 7 if present. No production release is created by building this source.

## Memory profiles

Use `aw power panel` or `aw power status`. Choose `aw power normal`, `aw power saver` (default), or `aw power extreme`. In the saving profiles, RustyFiles starts the index on demand, caps each thumbnail cache at 32 or 8 MiB and exits after the last window and active file work finish. Search-only idle limits are 10, 3 and 1 minute respectively. These changes take effect on the next file manager launch. Supported Edge profiles use a 5-minute or 30-second sleeping tab timeout unless another policy already exists. Microsoft personal account profiles do not support this policy.

`aw power vendors-on` optionally disables known NVIDIA recording settings, the AMD StartDVR task, HP Touchpoint Analytics automatic startup and the MuseHub login entry. This affects machine-wide startup and requires approval. Use `aw power vendors-off` or `aw power restore` to undo owned changes. Later user edits are preserved.

`aw memory report` includes live accounting and periodic handle growth. `aw memory recover` asks the monitor for a guarded sweep. Periodic growth alone never authorizes closing a process. Optional Dropbox recovery checks the signed owner, sync state, activity, growth, 10 minutes of input inactivity, two minutes of quiet I/O and an eight-hour cooldown. No forced close or standby purge.

## File and launcher integration

With folder and file associations enabled, RustyFiles prefers an installed IeumOffice, for all users or only the current one, for its supported documents, spreadsheets, presentations, pictures and diagrams. When enabled, WinRust Notepad (Wing Notepad) handles TXT, LOG, INI and CFG. IeumOffice retains MD and MARKDOWN. Wing PhotoView handles JFIF, TIF and TIFF. Wing Media Player handles MP3, WAV, WMA, M4A, AAC, FLAC, MP4, M4V, MKV, AVI, WMV, MOV and 3GP. Without IeumOffice, the Wing text and picture viewers remain available. Explicit Open With actions keep the selected application. Wing can restore a missing WinRustText handler previously chosen for TXT or LOG when no other extension depends on it. Existing WinRust registrations are preserved. On Windows 10 and 11 setup sets these default apps by itself. Uncheck that option before saving to keep existing choices. [The script](installer/defaults-ui.ps1) works through the visible windows of Windows, checks the chooser and selected app, and verifies the resulting shell handler for each extension. Stop by switching away or dismissing the chooser. Use `aw defaults` to review and resume only the outstanding types. Run `aw status` for a read-only summary. Use the manual buttons when the system UI differs.

Vicinae search uses the Wing Start menu links for the enabled file manager, notepad, calculator, photo viewer, media player, screenshot and process monitor. The optional Achmage voice map uses the same links. Turning Wing off or uninstalling restores owned entries and preserves later edits. Windows continues to display the security screen. When enabled, the machine-wide Argus registration also handles Task Manager from Ctrl+Alt+Delete. Its native setup checks that the interface opens and saves a recovery journal. Use **aw status** to check the route and **aw finish** to retry. Turning off Argus in settings or uninstalling Wing restores owned integrations and may require elevation. **aw off** keeps the machine-wide route. An existing independent Task Manager replacement is preserved. The upgrade also migrates stale Smooth file commands for Wing Notepad, PhotoView and Media Player without editing Windows UserChoice.

## Startup review and memory history

Run `aw diet` to review Windows and third-party applications, startup entries, scheduled tasks, services, process relationships and drivers. The 90-day review distinguishes launch records from evidence of interaction. Gaps in Windows history do not prove inactivity. Only explicitly selected user settings can change. `aw diet restore` restores owned changes and respects later edits. Turning ad personalization back on may create a new advertising ID.

Open `aw insights` for history and reboot comparisons. Import a saved x64 RAMMap file with `aw ram detail "C:\Diagnostics\sample.rmp"`. Argus shows the capture time separately from live memory. Mapped images, file views and driver views can overlap. Keep the original snapshot private. Wing retains five-minute observations for seven days and hourly summaries for 30 days. Use `aw leaks` or `aw leaks hourly`. Run `aw compare baseline` before the next normal restart and leave Wing startup enabled to collect three post-login points. Read `aw compare` after login. A growth alert warrants investigation and does not prove a leak.

## Memory and download notices

Run `aw care` to inspect recent growth, cloud status and the last maintenance result. Wing samples running processes by PID and start time for up to six hours. A spike is recorded in `aw handles`. It does not authorize closing arbitrary apps.

- `aw care auto-on` enables graceful Dropbox restarts for a signed client with one default sync root. Wing requires at least three hours of sustained private commit growth, a 512 MiB increase and at least 2 GiB committed with under 2 GiB available, or 3 GiB committed with the same growth conditions. It checks for inactive sync, light I/O, an idle user and no visible Dropbox windows. Automatic attempts are spaced at least eight hours apart. `aw care auto-off` disables them.
- `aw care quiet-on` asks only the signed ESTsoft ALNotify download helper to exit normally. This can silence both PDF and image completion notices. `aw care quiet-off` allows future starts. Both options are per-user opt-ins. All layouts exclude ALNotify from tiling. Only if the signed notification helper has logged its own exit and remains windowless and inactive may Wing terminate that specific instance after verifying identity, session and activity again. Dropbox receives only a normal shutdown request.
