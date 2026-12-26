# Lapis++ release engineering handoff

## Controlled wind-down, 26 December 2026

**Development candidates only. Public release readiness is unproven.** No releases, registry installation, promotion, merge to M8, qualification campaign, graph requests, or dependency downloads were performed. Continue only on **lapis-release-engineering**. The authoritative M8_3A_BATON.md at the base says NO-GO. Leave its gate, worker, evidence, rules, worktrees, SDKs and junctions alone.

Remote origin is https://github.com/JaimeAzcona/Lapis-CPP.git. Remote heads verified during wind-down before this documentation commit:

| Ref | Exact commit |
| --- | --- |
| lapis-release-engineering, last implementation | 8157f2073823574d23376654625d6a2811625fd9 |
| m8-wip, unchanged base | ac1027bb3733595bacaa997f4ea00b721559da4f |

The closing handoff itself is a documentation-only commit. Resolve that changing tip with the commands below. The implementation hash above is the source of the final small packages. No uncommitted implementation patches remain. No test run was interrupted during wind-down. All three subordinate agents have finished. Their detached worktrees are clean and retained for evidence. No agent branches require merging.

| Worktree | Location | Detached source or active branch |
| --- | --- | --- |
| Lead | C:\Users\jazco\Projects\Lapis-CPP\.worktrees\release | lapis-release-engineering |
| Settings | C:\Users\jazco\Projects\Lapis-CPP\.worktrees\re-ui | 003d9111887d1b3adcf45178cdb9f879b21a094e |
| Toolchains | C:\Users\jazco\Projects\Lapis-CPP\.worktrees\re-tools | d6e713a65afea8a29c14fc241a218efbab3bc9ec |
| Projects | C:\Users\jazco\Projects\Lapis-CPP\.worktrees\re-project | e71d734777cb5dd51a7a4a79e39deb07ea89dc22 |

The independent M8 checkout at C:\Users\jazco\.codex\worktrees\m8-wip\Lapis-CPP is off limits. Never recursively delete any worktree containing shared junctions. Run all commands below in the lead worktree. Paths in this document are relative to it unless absolute.

## Implemented checkpoints

| Commit | Scope and design |
| --- | --- |
| 57e42dfa9e21267510f56129c78b4d9d7995e37b | scripts/build-release.ps1 calls the pinned FPC 3.2.2, windres and WinLibs C++ compiler against precompiled Lazarus 4.6 packages. Private units and executables, no SDK updates or machine-specific fpc.cfg paths. |
| a109514e4a70b7f3ea8b354cb0c42e0495aac968 | AppLayout, LclMain, FormatSupport and LclProjectOptions. Installed marker uses Unicode LOCALAPPDATA\Lapis++\config-lazarus. Portable and unmarked development builds keep existing config-lazarus beside the executable. Explicit -c wins. Packaged tools avoid development fallbacks. Portable Projects suggested on save. About shows actual settings and distribution. LapisPalette.rc embeds existing devcpp.ico and manifest. |
| 6ca84c96ace9375d4853579071cebf0cf7b7fb08 | LclOptions, LclShortcuts, LclPythonOptions, LclExternalTools. Ctrl+1 through Ctrl+6, Revert, file pickers, default project language, accessible controls, searchable shortcuts, atomic persistence and validation. |
| 22e3f739ce0d9699667c3db83ed364d576d35faa and 88c51c2e1a81ceb31342e54186e7dc9de8ac6ccc | CompilerProfile, ToolchainProbe, LclToolchainSetup and main form integration. First-launch status and Tools > Toolchain Setup for trusted custom GCC or Clang pairs, architecture, version and GDB checks. Manual probes run on a bounded worker. Existing bundled startup probes are bounded. Custom profiles restore without running the saved executable. Stable profile key plus legacy index. Python and language server file availability reuses existing optional paths. No additional server launch. Failed shortcut saves roll back live bindings. |
| dc21478ecc38db345590263a63d0761a8feb5684 and ceeb1885631746c9098b3b98a7c4b9348f86801b | LclNewProject, ProjectTemplates, LclMain, Templates, DevProject and LclBuild. Strict new destinations, standalone source option, categorized starters, multi-file C and C++, template fixes. Existing confirmed-replace API retained for compatibility. WinLibs ld mis-encoded Unicode names. Direct GCC builds now use relative arguments and privately stage Unicode executable names before a wide rename. |
| 6e8455e9b06ecbeac78e6c32397e476a1c1df3e6 | FpcFiles, ProjectTemplates, PythonProject and LclPythonFold. Shared CREATE_NEW writer, empty-folder requirement for new Python projects, partial write rollback, reusable extension check independent of SynEdit. Existing folders use File > Open Folder. |
| 8157f2073823574d23376654625d6a2811625fd9 | scripts/make-release.ps1 and new-lapis-msi.ps1, docs/WINDOWS-DISTRIBUTION.md, tests/lazarus/ReleaseCabinet.cs and test-release-package.ps1. Uses Windows Installer COM and makecab already on Windows, no new installer SDK. Native per-user MSI with Start menu shortcut, optional .dev Open With feature, upgrade and downgrade rules. No wildcard removal or settings components. ZIP can include bundled C/C++ tools. Existing Delphi NSIS and make-portable.ps1 workflows retained. |

Use git diff --name-status ac1027b..8157f20 for the complete file list including dedicated test programs and templates.

## Evidence and artifacts

All local outputs are ignored by git. Keep them. No binaries were pushed.

- **Latest** dist\wind-down\Lapis++-0.1.0-win64.msi (4,096,000 bytes) and dist\wind-down\Lapis++-0.1.0-win64-portable-ide.zip (5,037,190 bytes), with SHA256SUMS. Both are IDE-only and unsigned. Final build in third_party\out\Release includes devcpp.exe (SHA-256 E87BAF8AD4EAD1BB0505AE625FABA2A913939961AB4EC8767D4A74C216201C45) and ConsolePauser.exe. Build success was observed in console. No full compiler transcript was saved for the IDE build.
- **Passed** final hash verification, ZIP extraction, MSI database checks for scope and actions, extraction of all 70 cabinet files and shared payload comparison. See third_party\out\wind-down-package.log and third_party\out\pkg 東-1229f772. Earlier IDE-only set under dist\test unicode 東 also passed. The .partial-* siblings hold staging and cabinet logs, including after successful output. No automatic deletion.
- **Earlier full bundle** dist\candidate1\Lapis++-0.1.0-win64-portable.zip (688,736,165 bytes, SHA-256 E40CED1D57F66F8E03C7EAD9388588343028A9145BB0DBDC78CD4772615E48D1) and accompanying IDE-only MSI. This run finished normally. It used the application source at ceeb188, before the final Python starter changes, and the packaging scripts subsequently committed at 8157f20. Its devcpp.exe matches the earlier Unicode test build. Both artifact checksums and the ZIP index of 28,594 entries with required tool names passed, see third_party\out\wind-down-index.log. Full extraction, individual tool contents and launch from that archive remain unverified. Keep the separate staging area dist\candidate1.partial-4187ca574cec465c90692ea103980838. No interrupted packaging job or owned test process remains.
- **Passed** six hidden-desktop startup checks after integration of setup at 88c51c2. Portable and installed marker fixtures covered fresh startup, preservation of an unknown INI key, Unicode and spaces, explicit -c, opening and closing Toolchain Setup with no compiler. Evidence in third_party\out\launch-8752bbb9b5fe4e969690ce62ea082cc5 and launch-fa75d3082f6f4a9383b3afc16ecf1bdc. Earlier launch-0cd2df61d6f24eee90d653a2e5dbeba7 failed with Unicode LocalAppData. Fixed using GetEnvironmentVariableUTF8. These tests used isolated application copies, not an actual installed product. They predate final project edits.
- **Passed** integrated toolchain checks 27, settings checks 19 including synthetic 192 DPI bounds, with logs third_party\out\check-tools.log and check-settings.log. WinLibs GCC 16.2.0, GDB 18.1 and LLVM-MinGW Clang 23.1.7. Probe failures, stale paths, shortcut conflicts and failed saves exercised. Compiler warnings remain in logs.
- **Passed** third_party\out\check-starters.log and projects-5faaa637 on final application source. Missing template fallback, 78 generation and safety checks, 8 Python checks including actual Python 3.14 execution via TBuild, 14 GCC and 10 Clang checks. Eight representative single/multi-file C and C++ programs compiled and ran with spaces, accented and CJK paths. Includes forced failed builds preserving old targets. Earlier check-projects.log predates Python changes. Generation and reopening cover more templates than execution.
- **Resolved during development** sandbox windres startup failed, native build succeeded with execution approval. Initial Python fixture compilation hit a FindClose namespace collision and a SynEdit widget linkage issue. Both fixed and rerun. Initial MSI verification script emitted null COM results and failed before assertions. Fixed and rerun. No failed exploratory output should be treated as evidence of acceptance.
- **Unexecuted** actual MSI installation, upgrade, downgrade, rollback, repair, uninstall, optional registry entries and shortcut behavior. Static MSI inspection proves none of those workflows. No full Core/Editor/M8 suites. No live debugger session, language server integration, new project picker automation or screen reader tests. No measured startup or idle resource comparison. No qualification evidence produced.

## Reproduction and continuation

PowerShell on this host, with the existing cache as a read-only input. Use a fresh suffix for each package. Some native commands require sandbox approval. HiddenDesktop.cs is required for GUI runs.

```powershell
Set-Location -LiteralPath 'C:\Users\jazco\Projects\Lapis-CPP\.worktrees\release'
git status -sb
git log -1 --format='%H %s'
git ls-remote origin refs/heads/lapis-release-engineering refs/heads/m8-wip
$deps = (Resolve-Path ../../third_party).Path
$sdk = "$deps\lazarus\sdk\{app}"
./scripts/build-release.ps1 -Dependencies $deps
./tests/lazarus/test-release-projects.ps1 -ThirdParty $deps -Toolchains -Python 'C:\Users\jazco\AppData\Local\Python\pythoncore-3.14-64\python.exe'
./tests/lazarus/test-toolchain-setup.ps1 -Sdk $sdk -Toolchains "$deps\toolchains"
./tests/lazarus/test-release-settings.ps1 -Sdk $sdk
$out = "dist\ide-$([guid]::NewGuid().ToString('N'))"
./scripts/make-release.ps1 -Dependencies $deps -IdeOnly -Output $out
./tests/lazarus/test-release-package.ps1 -Directory $out -Launch
```

Omit -IdeOnly with a different fresh output for a full portable ZIP alongside the same IDE-only MSI. The script copies multiple GB. The -Launch fixture copies the IDE and selected resources, deliberately excluding toolchains. It does not verify a full bundle in place. Scripts use some fixed output names. Preserve current logs and avoid concurrent builds.

## Priority next steps and release blockers

1. Verify the pushed head and preserve the evidence. Exercise the latest small packages with the focused hidden launcher. Verify actual full ZIP extraction to a short, writable location and the packaged IDE with its bundled compilers in place. Check DLL discovery with a clean PATH. No extra language-server processes without explicit approval.
2. Validate MSI authoring and lifecycle only in a disposable VM or sandbox with a disposable user. Check double-click experience, non-admin and Unicode profile, actual shortcut, no default association changes, opted-in Open With and uninstall cleanup. Test two different version numbers, downgrade rejection, interrupted setup, failed upgrade rollback, reinstall, settings and project sentinels. Do not run msiexec on the operator host.
3. Verify picker interactions, trust confirmation, compiler switching after removing a set, version compatibility and live GDB. There is a 32-custom-profile cap and no removal UI. Check the new project dialogs end to end, cancellation, native debugger and existing project compatibility. Unicode compiler install paths, custom Makefiles, DLLs, CMake and resource-heavy targets remain unverified. Tests used installed local toolchains at ASCII paths.
4. Remaining visual work includes toolbar, project and folder icons, replacement artwork, dark/light asset choices and DPI checks. Only the existing executable icon, MSI icon, file icon payload and About changes were delivered. Check real keyboard, Narrator, high contrast and mixed DPI. No splash screen or new logo.
5. Before public distribution, validate toolchain provenance and licensing, corresponding sources, asset approvals, signatures and version metadata. Full packaging currently copies installed tool directories. Consider streaming verified pinned archives to reduce staging I/O and exclude local changes. This optimization is unimplemented. No bit-for-bit reproducibility claim. Preserve legacy workflows.
