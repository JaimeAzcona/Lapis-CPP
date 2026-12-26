# Lapis++ Windows release engineering

Work only on **lapis-release-engineering** in .worktrees/release. Run `git log -1 --oneline` there for the exact HEAD including this record. Base ac1027bb3733595bacaa997f4ea00b721559da4f was verified against origin/m8-wip. M8_3A_BATON.md remains NO-GO. No qualification, graph requests, M8.3b, merges back or publishing.

## Roadmap and inventory

1. Build privately from the pinned local SDK. The old NSIS installers and launcher target Delphi. The Lazarus portable staging script disallows ZIP and custom output. Retain these legacy workflows. Add a Windows Installer package for the native IDE and a portable ZIP with an offline bundled-tools option.
2. Make the existing marker meaningful. Isolate installed settings from application files, keep portable config-lazarus and -c compatibility. Keep relative templates, helper executables and optional Python tools. Use existing artwork.
3. Connect the existing profile, Python and language settings to on-demand checks. Protect new project destinations and add practical starters. Improve native settings navigation and validation.
4. Validate actual archives, hidden-desktop startup, project and program execution. Keep real installer registration, upgrades and uninstall in a disposable Windows VM. Do not touch operator settings or registry.

## Build checkpoint

scripts/build-release.ps1 -Dependencies ../../third_party built devcpp.exe and static ConsolePauser.exe in third_party/out/Release in the isolated worktree. Direct FPC uses the precompiled SDK packages without rewriting its configuration or following absolute paths from fpc.cfg. The ordinary scripts/build-lazarus.ps1 remains available. No runtime or package verification yet. Next implement layout and packaging.

## Layout checkpoint after 57e42df

AppLayout.pas resolves installed LocalAppData, portable config-lazarus, -c and sibling toolchains. LclMain shows the mode and path in About and offers a portable Projects folder on save. LclProjectOptions and FormatSupport restrict repository fallbacks. LapisPalette.rc embeds the existing devcpp.ico. Run tests/lazarus/test-release-launch.ps1 -Payload third_party/out/Release with -Mode Portable and again with -Mode Installed. Six hidden desktop launches passed, covering fresh settings, reopening with an unknown key, Unicode paths and -c. The installed fixture uses redirected LOCALAPPDATA and a marker, without Windows Installer registration. The initial installed test exposed ANSI environment lookup, fixed with GetEnvironmentVariableUTF8.

## Native setup and settings

6ca84c9 and 22e3f73 integrate LclOptions, LclShortcuts, LclExternalTools, LclPythonOptions, CompilerProfile, ToolchainProbe, LclToolchainSetup and focused tests. LclMain wires Tools > Toolchain Setup, redirects missing compiler options, preserves stable compiler keys alongside the legacy position and rolls back unsaved shortcuts. No new automatic language server or download. Up to 32 local compiler sets, no removal UI yet.
The release build and both launch modes with -CheckSetup passed. The integrated tests/lazarus/test-toolchain-setup.ps1 and test-release-settings.ps1 passed 27 and 19 checks respectively. Use -Sdk '../../third_party/lazarus/sdk/{app}' for both and -Toolchains ../../third_party/toolchains for setup. Logs in third_party/out/check-*.log. Includes real compiler and GDB version checks, no debugging session. Manually verify trust picker, actual GDB debugging, screen readers and physical mixed-DPI operation.
