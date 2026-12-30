# Source and redistribution notes

Wing's own integration code is GPL-3.0-only. Components run as separate programs and keep their respective licenses. Exact upstream revisions, package versions and binary digests are in [wing.lock.json](wing.lock.json).

| Component | Upstream | Distribution |
|---|---|---|
| Smooth | [fursonek/smooth](https://github.com/fursonek/smooth) | Modified, [GPL-3.0](licenses/smooth-LICENSE.txt). Native settings pages, shortcut routing and workspace visibility. |
| LeopardWM | [laguna821/LeopardWM](https://github.com/laguna821/LeopardWM) | Modified, [GPL-3.0](licenses/LeopardWM-LICENSE.txt). Scoped profiles and bindings. |
| RustyFiles | [gelenmedya/rustyfiles](https://github.com/gelenmedya/rustyfiles) | Modified, [MIT](licenses/rustyfiles-LICENSE.txt). In-process name queries and integrated settings. |
| WinRust | [HuhDept/WinRust](https://github.com/HuhDept/WinRust) | Utilities and modified capture entry point, [MIT](licenses/WinRust-LICENSE-MIT.txt) or [Apache-2.0](licenses/WinRust-LICENSE-APACHE.txt). |
| Argus | [Ray-lea/Argus](https://github.com/Ray-lea/Argus) | Built from the pinned source with the Wing memory and handle view in `patches/Argus.patch`, [AGPL-3.0](licenses/Argus-LICENSE.txt). |
| PowerShell | [PowerShell/PowerShell](https://github.com/PowerShell/PowerShell) | Microsoft portable distribution, license and third-party notices in the runtime directory. |

The WinRust source archive omits its unrelated moderation test fixture `tests/moderation/fixtures.mjs`. The pinned commit identifies the full upstream tree. All build inputs for the bundled programs are retained.

For source redistribution run `python scripts/package.py source`. Keep the upstream archives, Wing source, patches, lockfiles, instructions and license notices alongside the matching installer. The package builder verifies pins before assembling anything. The release review must verify corresponding source and all required dependency notices before any binary distribution. The project has no affiliation with the upstream maintainers or Microsoft.

Microsoft Sysinternals RAMMap is an optional, separately obtained diagnostic tool. Wing reads a local saved snapshot. The installer contains neither RAMMap nor any captured system data.
