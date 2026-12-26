# Per-user MSI validation

Do not install on the development host. Authoring, reading the database and expanding the embedded cabinet require no installation. Use PowerShell 7.3 or later. From the release tree, for a fresh IDE-only output directory, run

~~~powershell
./tests/lazarus/test-release-package.ps1 -Directory dist/ide-rc -Launch
# Substitute the printed package evidence directory.
./tests/lazarus/new-msi-fixtures.ps1 -Installed 'third_party/out/pkg 東-xxxxxxxx/installed' -Output dist/guest-fixtures
~~~

The second script authors test databases with the next ProductVersion, updated inventory and one extra file. The application bytes are unchanged. The rollback database adds InstallExecute and a type 19 failure before InstallFinalize. These are never shipping packages. Use a real higher-version candidate as well when available. Keep staged files and logs for diagnosis.

The verifier checks user registry key paths, empty-directory removal, upgrade ranges, action sequence, shortcut, feature levels, file versions and cabinet contents. See Microsoft's [ICE38](https://learn.microsoft.com/en-us/windows/win32/msi/ice38), [RemoveFile](https://learn.microsoft.com/en-us/windows/win32/msi/removefile-table) and [RemoveExistingProducts](https://learn.microsoft.com/en-us/windows/win32/msi/removeexistingproducts-action) guidance. This is targeted inspection, not the full ICE suite.

## Approved guest only

1. Use a disposable Windows x64 VM approved by the operator. Disconnect host folder, clipboard and registry integration. Create a standard local user named LapisVmTest東 with a non-ASCII profile path. Sign in once, verify that the profile path contains Unicode and take a clean snapshot. Use a local PowerShell 7.3+ already provisioned by the operator.
2. Copy the base MSI, upgrade.msi, rollback.msi and tests/lazarus/test-msi-disposable.ps1 to a guest-local directory. Check digests against host outputs. Rename the guest copy of the base package to base.msi. In the guest run this from the fixture directory with the guest's actual computer name.

~~~powershell
./test-msi-disposable.ps1 -Base ./base.msi -Upgrade ./upgrade.msi -RollbackFixture ./rollback.msi -GuestComputer 'YOUR-VM-NAME' -ApprovedDisposableGuest
~~~

3. Retain the verbose logs printed by the script. Require successful fresh, repair, reinstall, removal, opt-in, failed-upgrade rollback, upgrade, downgrade rejection and uninstall assertions, including settings and project sentinels. Check that test-upgrade.txt is absent after rollback and uninstall. Investigate any system elevation or reboot request. Never retry on the host.
4. Revert to the clean snapshot. Double-click the base MSI without elevation. Verify Start launches the IDE, settings land under the guest account, a Unicode project opens, and default associations remain unchanged. Reinstall with ADDLOCAL=IDE,OpenWith and confirm the quoted verb opens a .dev file containing spaces and Unicode. Check both default and opt-in upgrades. Repeat with an explicit guest-local Unicode INSTALLDIR containing spaces. Inspect Apps repair and uninstall and confirm an unrelated file placed inside INSTALLDIR survives uninstall.
5. From a clean snapshot use guest-only basic UI installation with verbose logging. Cancel during progress, then rerun and verify a clean install. For deterministic interruption, snapshot the guest during the transaction after InstallInitialize, interrupt guest power, restart, wait for Installer recovery, then repair or reinstall. Repeat on upgrade from a working base. Capture Installer event logs, before/after registration, shortcuts, version, sentinel hashes and whether retry is possible. Require a consistent old or new installation. Restore the snapshot after each scenario. Record actual results separately.
