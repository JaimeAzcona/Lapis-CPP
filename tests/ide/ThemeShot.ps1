if (-not ('LapisThemeShot' -as [type])) {
    Add-Type -ReferencedAssemblies System.Drawing @'
using System; using System.Collections.Generic; using System.Drawing; using System.Runtime.InteropServices;
public static class LapisThemeShot {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
    // The most frequent colour (0xRRGGBB) inside control Ctl (inset by 4 px), from an image of the
    // top-level window Top; saves the whole image to Save when given.
    public static int ModeColor(IntPtr top, IntPtr ctl, string save) {
        SetThreadDpiAwarenessContext((IntPtr)(-4));
        RECT t, c; GetWindowRect(top, out t); GetWindowRect(ctl, out c);
        using (var bmp = new Bitmap(Math.Max(1, t.R - t.L), Math.Max(1, t.B - t.T))) {
            using (var g = Graphics.FromImage(bmp)) { IntPtr dc = g.GetHdc(); PrintWindow(top, dc, 2); g.ReleaseHdc(dc); }
            if (!string.IsNullOrEmpty(save)) bmp.Save(save, System.Drawing.Imaging.ImageFormat.Png);
            var counts = new Dictionary<int, int>(); int best = -1, bestN = 0;
            for (int y = Math.Max(0, c.T - t.T + 4); y < Math.Min(bmp.Height, c.B - t.T - 4); y++)
                for (int x = Math.Max(0, c.L - t.L + 4); x < Math.Min(bmp.Width, c.R - t.L - 4); x++) {
                    int k = bmp.GetPixel(x, y).ToArgb() & 0xFFFFFF; int n; counts.TryGetValue(k, out n); counts[k] = ++n;
                    if (n > bestN) { bestN = n; best = k; }
                }
            return best;
        }
    }
    // Pixels inside control Ctl whose channel mean is above Level (text on a dark ground).
    public static int BrightPixels(IntPtr top, IntPtr ctl, int level) {
        SetThreadDpiAwarenessContext((IntPtr)(-4));
        RECT t, c; GetWindowRect(top, out t); GetWindowRect(ctl, out c);
        using (var bmp = new Bitmap(Math.Max(1, t.R - t.L), Math.Max(1, t.B - t.T))) {
            using (var g = Graphics.FromImage(bmp)) { IntPtr dc = g.GetHdc(); PrintWindow(top, dc, 2); g.ReleaseHdc(dc); }
            int n = 0;
            for (int y = Math.Max(0, c.T - t.T); y < Math.Min(bmp.Height, c.B - t.T); y++)
                for (int x = Math.Max(0, c.L - t.L); x < Math.Min(bmp.Width, c.R - t.L); x++) {
                    var p = bmp.GetPixel(x, y); if ((p.R + p.G + p.B) / 3 > level) n++;
                }
            return n;
        }
    }
}
'@
}
