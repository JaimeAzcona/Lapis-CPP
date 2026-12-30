#!/bin/bash
# All regressions of the Lazarus version, one after another, up to 2.5 hours. Most of it are the methods. Run it
# with Git Bash from anywhere:  tests/lazarus/test-all.sh <name of an output folder>
# Windows open on a hidden desktop only. Logs are in third_party/out/<name>.
# Ends with exit code 1 if anything failed.
export MSYS2_ARG_CONV_EXCL='*'
cd "$(dirname "$0")/../.." || exit 9
W=$(cygpath -w "$PWD"); O=third_party/out/${1:?name of an output folder}; [ ! -e "$O" ] || { echo "Output already exists"; exit 9; }; mkdir -p "$O"; WO="$W\\third_party\\out\\$1"
PS="powershell -NoProfile -ExecutionPolicy Bypass -File"
H=$O/HiddenDesktop.exe; E="$W\\third_party\\out\\EditorTests\\EditorTests.exe"
[ -f "$H" ] || powershell -NoProfile -Command "Add-Type -Path '$W\\tests\\lazarus\\HiddenDesktop.cs' -OutputAssembly '$WO\\HiddenDesktop.exe' -OutputType ConsoleApplication" || exit 9
# The truths of the methods need it. Better now than after an hour.
python -c 'import sys; sys.exit(sys.version_info < (3, 12))' || { echo "Python 3.12 or newer is missing"; exit 9; }
BAD=0
told() {
    local failures
    failures=$(grep -ac '^[[:blank:]]*FAIL' "$O/$1.log")
    [ "$2" = 0 ] && [ "$failures" = 0 ] || BAD=1
    echo "$1 exit $2, pass $(grep -ac '^ *PASS\|^  pass' "$O/$1.log"), fail $failures  $(grep -aE 'checks passed|not passed' "$O/$1.log" | tail -2 | tr -d '\r' | tr '\n' ' ')"
}
echo "at $(git log --oneline -1)"
for t in Isolation "Core -Toolchains" IDE; do n=${t%% *}; $PS scripts/build-lazarus.ps1 -Target $t > $O/$n.log 2>&1; told $n $?; done
$PS tests/lazarus/test-release-projects.ps1 -Toolchains > $O/projects.log 2>&1; told projects $?
"$H" 1700 "$PS $W\\scripts\\build-lazarus.ps1 -Target EditorTests -Toolchains" > $O/editor.log 2>&1; told editor $?
for m in documents spider-host spider-python language-guards; do mkdir -p $O/cfg-$m; "$H" 900 "\"$E\" --$m -c \"$WO\\cfg-$m\"" > $O/$m.log 2>&1; told $m $?; done
for s in test-python test-recovery test-diagnostics test-spider-debug; do "$H" 1900 "$PS $W\\tests\\lazarus\\$s.ps1" > $O/$s.log 2>&1; told $s $?; done
$PS tests/lazarus/test-ide-views.ps1 > $O/test-ide-views.log 2>&1; told test-ide-views $?
$PS tests/lazarus/test-locations.ps1 -Seeds 1,2,3 -Out "$1-locations" > $O/locations.log 2>&1; told locations $?
$PS tests/lazarus/test-file-watch.ps1 -Out "$1-file-watch" > $O/file-watch.log 2>&1; told file-watch $?
$PS tests/lazarus/test-transport.ps1 -Out "$1-transport" > $O/transport.log 2>&1; told transport $?
grep -a "^  FAIL" $O/transport.log
$PS tests/lazarus/test-methods.ps1 -Seconds 14400 -Out "$1-methods" > $O/methods.log 2>&1; told methods $?
$PS tests/lazarus/test-discovery.ps1 > $O/discovery.log 2>&1; told discovery $?
$PS tests/lazarus/test-discovery-live.ps1 > $O/discovery-live.log 2>&1; told discovery-live $?
$PS tests/lazarus/test-ide-discovery.ps1 > $O/ide-discovery.log 2>&1; told ide-discovery $?
$PS tests/lazarus/test-ide-explore.ps1 > $O/ide-explore.log 2>&1; told ide-explore $?
$PS tests/lazarus/test-pyright-pauses.ps1 -Out "$1-pauses" > $O/pyright-pauses.log 2>&1; told pyright-pauses $?
$PS tests/lazarus/test-campaign.ps1 > $O/campaign.log 2>&1; told campaign $?
python -B tests/lazarus/test_verify_preparation.py > $O/verify-preparation.log 2>&1; told verify-preparation $?
python -B tests/lazarus/test_verify_relationships.py > $O/verify-relationships.log 2>&1; told verify-relationships $?
python -B tests/lazarus/test_verify_native_delivery.py > $O/verify-native-delivery.log 2>&1; told verify-native-delivery $?
python -B tests/lazarus/test_native_evidence.py > $O/native-evidence.log 2>&1; told native-evidence $?
python -B tests/lazarus/test_qualify_passive.py > $O/qualify-passive.log 2>&1; told qualify-passive $?
python -B tests/lazarus/test_make_qualification_plan.py > $O/qualification-plan.log 2>&1; told qualification-plan $?
python -B tests/lazarus/test_native_scopes.py > $O/native-scopes.log 2>&1; told native-scopes $?
python -B tests/lazarus/test_native_gate_artifacts.py > $O/native-gates.log 2>&1; told native-gates $?
python -B tests/lazarus/test_planned_arm_adapter.py > $O/planned-arms.log 2>&1; told planned-arms $?
python -B tests/lazarus/test_verify_gate_artifacts.py > $O/verify-gates.log 2>&1; told verify-gates $?
# The gate is closed: the program must not contain the graph's requests. The other
# name is a control, which shows that the search itself works.
X=third_party/out/IDE/devcpp.exe
G=$(grep -a -o 'TGraphBroker\|TGraphLane' $X | wc -l); K=$(grep -a -o TGitWorker $X | wc -l)
echo "graph names in the program: $G, control: $K"
[ "$G" = 0 ] && [ "$K" -gt 0 ] || BAD=1
[ $BAD = 0 ] && echo "ALL PASSED" || echo "SOMETHING FAILED"
exit $BAD
