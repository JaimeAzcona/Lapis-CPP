# Lapis++ Windows release engineering

Work only on **lapis-release-engineering** in .worktrees/release. Run `git log -1 --oneline` there for the exact HEAD including this record. Base ac1027bb3733595bacaa997f4ea00b721559da4f was verified against origin/m8-wip. M8_3A_BATON.md remains NO-GO. No qualification, graph requests, M8.3b, merges back or publishing.

## Roadmap and inventory

1. Build privately from the pinned local SDK. The old NSIS installers and launcher target Delphi. The Lazarus portable staging script disallows ZIP and custom output. Retain these legacy workflows. Add a Windows Installer package for the native IDE and a portable ZIP with an offline bundled-tools option.
2. Make the existing marker meaningful. Isolate installed settings from application files, keep portable config-lazarus and -c compatibility. Keep relative templates, helper executables and optional Python tools. Use existing artwork.
3. Connect the existing profile, Python and language settings to on-demand checks. Protect new project destinations and add practical starters. Improve native settings navigation and validation.
4. Validate actual archives, hidden-desktop startup, project and program execution. Keep real installer registration, upgrades and uninstall in a disposable Windows VM. Do not touch operator settings or registry.

## Build checkpoint

scripts/build-release.ps1 -Dependencies ../../third_party built devcpp.exe and static ConsolePauser.exe in third_party/out/Release in the isolated worktree. Direct FPC uses the precompiled SDK packages without rewriting its configuration or following absolute paths from fpc.cfg. The ordinary scripts/build-lazarus.ps1 remains available. No runtime or package verification yet. Next implement layout and packaging.
