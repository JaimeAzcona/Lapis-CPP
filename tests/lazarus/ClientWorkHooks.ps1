# Build-only instrumentation. Every method must have one top-level body.
function Wrap-ClientWork([string]$method, [int]$kind, [bool]$foreign = $false) {
    $pattern = '(?ms)^(?<head>(?:procedure|function) ' + [regex]::Escape($method) +
        '\b[^\n]*\n(?:(?!^(?:procedure|function|constructor|destructor|initialization|finalization) ).)*?^begin\n)(?<body>.*?)^end;'
    $matches = [regex]::Matches($script:unit, $pattern)
    if ($matches.Count -ne 1) { throw "Cannot wrap $method, found $($matches.Count)" }
    $m = $matches[0]
    $flag = if ($foreign) { 'True' } else { 'False' }
    $replacement = $m.Groups['head'].Value + "  ClientWorkEnter($kind, $flag);\n  try\n" +
        $m.Groups['body'].Value + "  finally\n    ClientWorkLeave;\n  end;\nend;"
    $replacement = $replacement.Replace('\n', "`n")
    $script:unit = $script:unit.Substring(0, $m.Index) + $replacement +
        $script:unit.Substring($m.Index + $m.Length)
}
