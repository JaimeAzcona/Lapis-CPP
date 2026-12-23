# Attributes sampler gaps in a measure-spider-memory.ps1 -Witness run. For every
# interval over -LimitMs it reports what the matched witnesses did at that time.
param([Parameter(Mandatory)][string]$RunDir, [double]$LimitMs = 20)
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @"
using System; using System.IO; using System.Collections.Generic; using System.Globalization;
public static class SpiderGaps {
    static double F(string s) { return double.Parse(s, CultureInfo.InvariantCulture); }
    static List<double[]> Read(string file, int column) {
        var rows = new List<double[]>();
        if (!File.Exists(file)) return rows;
        bool header = true;
        foreach (var line in File.ReadLines(file)) {
            if (header) { header = false; continue; }
            var p = line.Split(',');
            rows.Add(new[] { F(p[0]), F(p[column]) });
        }
        return rows;
    }
    // Longest witness interval that overlaps [from,to], both in ticks.
    static double Over(List<double[]> rows, double from, double to, double ticks, bool startStamp) {
        double worst = -1;
        foreach (var r in rows) {
            double a = startStamp ? r[0] : r[0] - r[1] * ticks, b = startStamp ? r[0] + r[1] * ticks : r[0];
            if (b > from && a < to && r[1] > worst) worst = r[1];
        }
        return worst;
    }
    static double Max(List<double[]> rows) { double m = -1; foreach (var r in rows) m = Math.Max(m, r[1]); return m; }
    public static IEnumerable<string> Run(string dir, double limit, double ticks) {
        var normal = Read(Path.Combine(dir, "witness-normal.csv"), 1);
        var high = Read(Path.Combine(dir, "witness-high.csv"), 1);
        var ui = Read(Path.Combine(dir, "ui.csv"), 1);
        var marks = new List<KeyValuePair<string, double>>();
        foreach (var line in File.ReadAllLines(Path.Combine(dir, "marks.csv"))) {
            var p = line.Replace("\"", "").Split(',');
            double q;
            if (double.TryParse(p[1], out q)) marks.Add(new KeyValuePair<string, double>(p[0], q));
        }
        double prior = 0, read = 0, worst = 0; int gc = 0, over = 0, n = 0;
        var result = new List<string>();
        foreach (var line in File.ReadLines(Path.Combine(dir, "samples.csv"))) {
            var p = line.Split(','); double q;
            if (!double.TryParse(p[0], out q)) continue;
            if (n++ > 0) {
                double gap = (q - prior) / ticks;
                worst = Math.Max(worst, gap);
                if (gap > limit) {
                    over++;
                    string phase = "Launch";
                    foreach (var m in marks) if (q >= m.Value) phase = m.Key;
                    result.Add(string.Format(CultureInfo.InvariantCulture,
                        "  gap={0:F3} phase={1} query={2:F3} gc={3} witness_normal={4:F3} witness_high={5:F3} ide_ui={6:F3} qpc={7:F0}",
                        gap, phase, read / ticks, int.Parse(p[11]) - gc, Over(normal, prior, q, ticks, false),
                        Over(high, prior, q, ticks, false), Over(ui, prior, q, ticks, true), prior));
                }
            }
            prior = q; read = F(p[9]); gc = int.Parse(p[11]);
        }
        result.Insert(0, string.Format(CultureInfo.InvariantCulture,
            "{0} samples={1} max={2:F3} over={3} witness_normal_max={4:F3} witness_high_max={5:F3} ide_ui_max={6:F3}",
            Path.GetFileName(dir), n, worst, over, Max(normal), Max(high), Max(ui)));
        return result;
    }
}
"@
Get-ChildItem -LiteralPath $RunDir -Directory | Where-Object { Test-Path "$($_.FullName)\samples.csv" } |
    ForEach-Object { [SpiderGaps]::Run($_.FullName, $LimitMs, [Diagnostics.Stopwatch]::Frequency / 1000.0) }
