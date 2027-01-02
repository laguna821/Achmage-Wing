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

Wing 1.5.2 keeps WinRust 0.9.0 as its base. The distributed patch includes upstream changes for [incomplete Notepad sessions](https://github.com/HuhDept/WinRust/commit/83b04a52cdb67992e5c1698a0a9aa7ffb3af8803), [horizontal CJK fonts](https://github.com/HuhDept/WinRust/commit/0261024286b7123f8190f33c29c708791b5e3510) and [fullwidth calculator input](https://github.com/HuhDept/WinRust/commit/7cd4e79b9c2785e8eae93b133547b6ca13f38de7). The calculator also uses the [decimal grouping parser from WinRust 0.9.1](https://github.com/HuhDept/WinRust/blob/4ff03850167daf2408a3c9e5fb5c513812ba3102/common/src/numbers.rs). Wing adapts the test fixtures, protects drafts left outside an incomplete session index and adds its own capture session controls. The Smooth 0.6.0 patch includes shortcut routing for those controls. Argus is built from [0.10.1](https://github.com/Ray-lea/Argus/commit/f5dcdf717a2207e322218ed03a403c9b4dbb54e8).

The WinRust source archive omits its unrelated moderation test fixture `tests/moderation/fixtures.mjs`. The pinned commit identifies the full upstream tree. All build inputs for the bundled programs are retained.

For source redistribution run `python scripts/package.py source`. Keep the upstream archives, Wing source, patches, lockfiles, instructions and license notices alongside the matching installer. The package builder verifies pins before assembling anything. The release review must verify corresponding source and all required dependency notices before any binary distribution. The project has no affiliation with the upstream maintainers or Microsoft.

Microsoft Sysinternals RAMMap is an optional, separately obtained diagnostic tool. Wing reads a local saved snapshot. The installer contains neither RAMMap nor any captured system data.
