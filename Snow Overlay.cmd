// 2>nul||@goto :batch
/*
:batch
@echo off
setlocal
set "DIR=%LOCALAPPDATA%\SnowOverlay"
set "EXE=%DIR%\SnowOverlay-3.exe"
set "CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%CSC%" set "CSC=%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe"
if exist "%EXE%" goto run
if not exist "%DIR%" mkdir "%DIR%"
echo Building the snow overlay, one moment...
"%CSC%" /nologo /target:winexe /optimize+ /out:"%EXE%" /r:System.dll /r:System.Drawing.dll /r:System.Windows.Forms.dll "%~f0"
if exist "%EXE%" goto run
echo.
echo Build failed. Please send a screenshot of this window.
pause
exit /b 1
:run
start "" "%EXE%"
exit /b 0
*/
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

static class Native
{
    [StructLayout(LayoutKind.Sequential)] public struct PT { public int X, Y; public PT(int x, int y) { X = x; Y = y; } }
    [StructLayout(LayoutKind.Sequential)] public struct RC { public int L, T, R, B; }
    [StructLayout(LayoutKind.Sequential, Pack = 1)] public struct BLEND { public byte Op, Flags, Alpha, Format; }
    [StructLayout(LayoutKind.Sequential)]
    public struct BMI
    {
        public int Size, Width, Height; public short Planes, Bits;
        public int Compression, ImageSize, XPpm, YPpm, Used, Important, Colors;
    }
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr h, IntPtr dc);
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool UpdateLayeredWindow(IntPtr h, IntPtr dst, ref PT pos, ref PT size, IntPtr src, ref PT srcPos, int key, ref BLEND b, int flags);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RC r);
    [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    public delegate bool EnumProc(IntPtr h, IntPtr p);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr p);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int index);
    [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int attr, out int value, int size);
    [DllImport("gdi32.dll")] public static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] public static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] public static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
    [DllImport("gdi32.dll")] public static extern bool DeleteObject(IntPtr o);
    [DllImport("gdi32.dll")] public static extern IntPtr CreateDIBSection(IntPtr dc, ref BMI bmi, int usage, out IntPtr bits, IntPtr sec, int off);
}

static class Fullscreen
{
    // True when a fullscreen or borderless fullscreen window is showing on this monitor, focused or not.
    public static bool On(Rectangle area)
    {
        IntPtr front = Native.GetForegroundWindow();
        if (front != IntPtr.Zero && Covers(front, area) && !IsMaximized(front) && !IsShell(front)) return true;

        bool found = false;
        // Windows come front to back, so a maximized window hides any fullscreen window behind it.
        Native.EnumWindows(delegate(IntPtr h, IntPtr p)
        {
            if (!Native.IsWindowVisible(h) || Native.IsIconic(h)) return true;
            // skip click-through, tool and no-activate windows: other overlays, and our own snow
            if ((Native.GetWindowLong(h, -20) & (0x20 | 0x80 | 0x08000000)) != 0) return true;
            bool maximized = IsMaximized(h);
            if (maximized ? !Contains(h, area.Left + area.Width / 2, area.Top + area.Height / 2) : !Covers(h, area)) return true;
            if (IsCloaked(h) || IsShell(h)) return true;
            found = !maximized;
            return false;
        }, IntPtr.Zero);
        return found;
    }

    static bool Covers(IntPtr h, Rectangle a)
    {
        Native.RC r;
        return Native.GetWindowRect(h, out r) && r.L <= a.Left && r.T <= a.Top && r.R >= a.Right && r.B >= a.Bottom;
    }

    static bool Contains(IntPtr h, int x, int y)
    {
        Native.RC r;
        return Native.GetWindowRect(h, out r) && x >= r.L && x < r.R && y >= r.T && y < r.B;
    }

    // Some borderless apps are technically maximized, but only normal windows keep a title bar or sizing frame.
    static bool IsMaximized(IntPtr h)
    {
        int style = Native.GetWindowLong(h, -16);
        return Native.IsZoomed(h) && ((style & 0xC00000) == 0xC00000 || (style & 0x40000) != 0);
    }

    // Windows on another virtual desktop and suspended apps are "visible" but cloaked.
    static bool IsCloaked(IntPtr h)
    {
        int v;
        return Native.DwmGetWindowAttribute(h, 14, out v, 4) == 0 && v != 0;
    }

    // Desktop, taskbar, Start menu and Alt+Tab can span the whole monitor too.
    static bool IsShell(IntPtr h)
    {
        StringBuilder s = new StringBuilder(64);
        Native.GetClassName(h, s, 64);
        string c = s.ToString();
        return c == "Progman" || c == "WorkerW" || c == "Shell_TrayWnd" || c == "Shell_SecondaryTrayWnd"
            || c == "Windows.UI.Core.CoreWindow" || c == "XamlExplorerHostIslandWindow";
    }
}

class Flake { public double X, Y, R, Speed, Phase, Alpha; }

class SnowWindow : Form
{
    readonly Rectangle area;
    readonly Random rnd = new Random(Guid.NewGuid().GetHashCode());
    readonly List<Flake> flakes = new List<Flake>();
    readonly List<Rectangle> dirty = new List<Rectangle>();
    readonly double scale;
    IntPtr dc, bmp, old, bits;
    double time, sinceCheck = 1;
    bool covered;

    public SnowWindow(Rectangle a)
    {
        area = a;
        scale = Math.Max(0.8, a.Height / 1080.0);
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        Bounds = a;
    }

    protected override bool ShowWithoutActivation { get { return true; } }

    protected override CreateParams CreateParams
    {
        get
        {
            CreateParams p = base.CreateParams;
            // layered, click-through, no taskbar/Alt+Tab entry, on top, never takes focus
            p.ExStyle |= 0x80000 | 0x20 | 0x80 | 0x8 | 0x08000000;
            return p;
        }
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        Release();
        Native.BMI b = new Native.BMI();
        b.Size = 40; b.Width = area.Width; b.Height = -area.Height; b.Planes = 1; b.Bits = 32;
        dc = Native.CreateCompatibleDC(IntPtr.Zero);
        bmp = Native.CreateDIBSection(dc, ref b, 0, out bits, IntPtr.Zero, 0);
        old = Native.SelectObject(dc, bmp);
    }

    protected override void OnHandleDestroyed(EventArgs e) { Release(); base.OnHandleDestroyed(e); }

    void Release()
    {
        if (dc == IntPtr.Zero) return;
        Native.SelectObject(dc, old); Native.DeleteObject(bmp); Native.DeleteDC(dc);
        dc = bmp = bits = IntPtr.Zero;
        dirty.Clear();
    }

    Flake Make(bool anywhere)
    {
        double z = rnd.NextDouble(); z *= z;
        Flake f = new Flake();
        f.R = (0.9 + z * 2.0) * scale;
        f.Speed = (22 + z * 45 + rnd.NextDouble() * 10) * scale;
        f.Alpha = 0.45 + z * 0.55;
        f.Phase = rnd.NextDouble() * 6.283;
        f.X = rnd.NextDouble() * area.Width;
        f.Y = anywhere ? rnd.NextDouble() * area.Height : -8 - rnd.NextDouble() * 60;
        return f;
    }

    public void Tick(double dt, int perScreen, double opacity, bool square, bool pauseOnFullscreen)
    {
        if (bits == IntPtr.Zero) return;
        sinceCheck += dt;
        if (sinceCheck >= 0.25) { sinceCheck = 0; covered = Fullscreen.On(area); }
        if (pauseOnFullscreen && covered) { if (Visible) Hide(); return; }
        if (!Visible) Show();

        time += dt;
        int want = (int)(perScreen * (double)area.Width / area.Height / 1.78);
        while (flakes.Count < want) flakes.Add(Make(true));
        if (flakes.Count > want) flakes.RemoveRange(want, flakes.Count - want);

        foreach (Rectangle r in dirty)
            for (int y = r.Top; y < r.Bottom; y++)
                for (int x = r.Left; x < r.Right; x++)
                    Marshal.WriteInt32(bits, (y * area.Width + x) * 4, 0);
        dirty.Clear();

        double wind = 7 * Math.Sin(time * 0.13) * scale;
        for (int i = 0; i < flakes.Count; i++)
        {
            Flake f = flakes[i];
            f.Y += f.Speed * dt;
            f.X += (wind + Math.Sin(time * 0.9 + f.Phase) * 9 * scale) * dt;
            if (f.X < -8) f.X += area.Width + 16;
            if (f.X > area.Width + 8) f.X -= area.Width + 16;
            if (f.Y > area.Height + 8) { f = Make(false); flakes[i] = f; }
            DrawFlake(f, opacity, square);
        }

        Native.PT pos = new Native.PT(area.Left, area.Top), size = new Native.PT(area.Width, area.Height), zero = new Native.PT(0, 0);
        Native.BLEND b = new Native.BLEND(); b.Alpha = 255; b.Format = 1;
        Native.UpdateLayeredWindow(Handle, IntPtr.Zero, ref pos, ref size, dc, ref zero, 0, ref b, 2);
    }

    void DrawFlake(Flake f, double opacity, bool square)
    {
        int x0 = Math.Max(0, (int)Math.Floor(f.X - f.R - 1)), x1 = Math.Min(area.Width, (int)Math.Ceiling(f.X + f.R + 1));
        int y0 = Math.Max(0, (int)Math.Floor(f.Y - f.R - 1)), y1 = Math.Min(area.Height, (int)Math.Ceiling(f.Y + f.R + 1));
        if (x1 <= x0 || y1 <= y0) return;
        dirty.Add(new Rectangle(x0, y0, x1 - x0, y1 - y0));
        for (int y = y0; y < y1; y++)
            for (int x = x0; x < x1; x++)
            {
                double dx = x + 0.5 - f.X, dy = y + 0.5 - f.Y;
                // how much of this pixel the flake covers
                double e = square
                    ? Math.Min(1, f.R + 0.5 - Math.Abs(dx)) * Math.Min(1, Math.Max(0, f.R + 0.5 - Math.Abs(dy)))
                    : (f.R + 0.6 - Math.Sqrt(dx * dx + dy * dy)) / 1.4;
                if (e <= 0) continue;
                int a = (int)(Math.Min(1, e) * f.Alpha * opacity * 255);
                int o = (y * area.Width + x) * 4;
                if (a <= ((Marshal.ReadInt32(bits, o) >> 24) & 255)) continue;
                Marshal.WriteInt32(bits, o, (a << 24) | ((a * 232 / 255) << 16) | ((a * 241 / 255) << 8) | a);
            }
    }
}

// Tray settings as "name=number" lines. Read once at startup, written only when a setting is clicked.
static class Settings
{
    static readonly string file = Path.Combine(Environment.GetEnvironmentVariable("LOCALAPPDATA") ?? "", "SnowOverlay", "settings.txt");
    static readonly Dictionary<string, int> values = Load();

    static Dictionary<string, int> Load()
    {
        Dictionary<string, int> d = new Dictionary<string, int>();
        try
        {
            foreach (string line in File.ReadAllLines(file))
            {
                string[] kv = line.Split('=');
                int v;
                if (kv.Length == 2 && int.TryParse(kv[1], out v)) d[kv[0].Trim()] = v;
            }
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
        return d;
    }

    public static int Get(string name, int count, int fallback)
    {
        int v;
        return values.TryGetValue(name, out v) && v >= 0 && v < count ? v : fallback;
    }

    public static void Set(string name, int value)
    {
        values[name] = value;
        List<string> lines = new List<string>();
        foreach (KeyValuePair<string, int> kv in values) lines.Add(kv.Key + "=" + kv.Value);
        try { Directory.CreateDirectory(Path.GetDirectoryName(file)); File.WriteAllLines(file, lines.ToArray()); }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }
}

// "Start with Windows", kept in the current user's Run key. No admin rights needed.
static class Autostart
{
    const string Run = @"Software\Microsoft\Windows\CurrentVersion\Run";
    const string Approved = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";
    const string Name = "SnowOverlay";

    static bool Registered
    {
        get { using (RegistryKey k = Registry.CurrentUser.OpenSubKey(Run)) return k != null && k.GetValue(Name) != null; }
    }

    public static bool Enabled
    {
        get
        {
            if (!Registered) return false;
            // Task Manager turns an entry off by storing an odd first byte here
            using (RegistryKey k = Registry.CurrentUser.OpenSubKey(Approved))
            {
                byte[] b = k == null ? null : k.GetValue(Name) as byte[];
                return b == null || b.Length == 0 || (b[0] & 1) == 0;
            }
        }
        set
        {
            using (RegistryKey k = Registry.CurrentUser.OpenSubKey(Approved, true)) if (k != null) k.DeleteValue(Name, false);
            using (RegistryKey k = Registry.CurrentUser.CreateSubKey(Run))
                if (value) k.SetValue(Name, "\"" + Application.ExecutablePath + "\""); else k.DeleteValue(Name, false);
        }
    }

    // A new version has a new file name, so point an existing entry at the program that is running now.
    public static void Refresh()
    {
        if (!Registered) return;
        using (RegistryKey k = Registry.CurrentUser.CreateSubKey(Run)) k.SetValue(Name, "\"" + Application.ExecutablePath + "\"");
    }
}

class App : ApplicationContext
{
    readonly List<SnowWindow> windows = new List<SnowWindow>();
    readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
    readonly NotifyIcon tray = new NotifyIcon();
    readonly System.Diagnostics.Stopwatch clock = System.Diagnostics.Stopwatch.StartNew();
    readonly EventWaitHandle quit;
    double last;
    int amount;
    double opacity;
    bool paused, square, pauseOnFullscreen, rebuild = true;

    public App(EventWaitHandle q)
    {
        quit = q;
        ContextMenuStrip m = new ContextMenuStrip();
        ToolStripMenuItem p = new ToolStripMenuItem("Pause");
        p.Click += delegate
        {
            paused = !paused; p.Checked = paused; last = clock.Elapsed.TotalSeconds;
            foreach (SnowWindow w in windows) if (paused) w.Hide(); else w.Show();
        };
        m.Items.Add(p);
        ToolStripMenuItem f = new ToolStripMenuItem("Pause on fullscreen");
        f.Checked = pauseOnFullscreen = Settings.Get(f.Text, 2, 1) == 1;
        f.Click += delegate { f.Checked = pauseOnFullscreen = !pauseOnFullscreen; Settings.Set(f.Text, pauseOnFullscreen ? 1 : 0); };
        m.Items.Add(f);
        m.Items.Add(Group("Shape", new string[] { "Round", "Square" }, 0, delegate(int i) { square = i == 1; }));
        m.Items.Add(Group("Amount", new string[] { "Light", "Normal", "Heavy" }, 1, delegate(int i) { amount = new int[] { 50, 110, 260 }[i]; }));
        m.Items.Add(Group("Visibility", new string[] { "Subtle", "Medium", "Strong" }, 0, delegate(int i) { opacity = new double[] { 0.5, 0.7, 0.95 }[i]; }));
        m.Items.Add(new ToolStripSeparator());
        Autostart.Refresh();
        ToolStripMenuItem a = new ToolStripMenuItem("Start with Windows");
        a.Checked = Autostart.Enabled;
        a.Click += delegate { Autostart.Enabled = !a.Checked; a.Checked = Autostart.Enabled; };
        m.Opening += delegate { a.Checked = Autostart.Enabled; };
        m.Items.Add(a);
        m.Items.Add("Quit", null, delegate { Quit(); });
        tray.Icon = MakeIcon(); tray.Text = "Snow Overlay"; tray.ContextMenuStrip = m; tray.Visible = true;
        SystemEvents.DisplaySettingsChanged += delegate { rebuild = true; };
        timer.Interval = 30; timer.Tick += Tick; timer.Start();
    }

    static ToolStripMenuItem Group(string title, string[] names, int fallback, Action<int> set)
    {
        int start = Settings.Get(title, names.Length, fallback);
        set(start);
        ToolStripMenuItem g = new ToolStripMenuItem(title);
        for (int i = 0; i < names.Length; i++)
        {
            int n = i;
            ToolStripMenuItem it = new ToolStripMenuItem(names[i]);
            it.Checked = i == start;
            it.Click += delegate { foreach (ToolStripMenuItem o in g.DropDownItems) o.Checked = o == it; set(n); Settings.Set(title, n); };
            g.DropDownItems.Add(it);
        }
        return g;
    }

    static Icon MakeIcon()
    {
        Bitmap b = new Bitmap(32, 32);
        using (Graphics g = Graphics.FromImage(b))
        using (Pen p = new Pen(Color.FromArgb(150, 205, 255), 3))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.TranslateTransform(16, 16);
            for (int i = 0; i < 6; i++) { g.DrawLine(p, 0, 0, 0, -14); g.DrawLine(p, 0, -8, 4, -12); g.DrawLine(p, 0, -8, -4, -12); g.RotateTransform(60); }
        }
        return Icon.FromHandle(b.GetHicon());
    }

    void Tick(object s, EventArgs e)
    {
        if (quit.WaitOne(0)) { Quit(); return; }
        if (rebuild)
        {
            rebuild = false;
            foreach (SnowWindow w in windows) w.Close();
            windows.Clear();
            foreach (Screen sc in Screen.AllScreens) { SnowWindow w = new SnowWindow(sc.Bounds); windows.Add(w); if (!paused) w.Show(); }
        }
        if (paused) return;
        double now = clock.Elapsed.TotalSeconds, dt = Math.Min(0.1, now - last);
        last = now;
        foreach (SnowWindow w in windows) w.Tick(dt, amount, opacity, square, pauseOnFullscreen);
    }

    void Quit() { timer.Stop(); tray.Visible = false; ExitThread(); }

    [STAThread]
    static void Main()
    {
        bool first;
        using (EventWaitHandle q = new EventWaitHandle(false, EventResetMode.AutoReset, "SnowOverlayQuit", out first))
        {
            if (!first) { q.Set(); return; }
            try { if (!Native.SetProcessDpiAwarenessContext(new IntPtr(-4))) Native.SetProcessDPIAware(); }
            catch (EntryPointNotFoundException) { Native.SetProcessDPIAware(); }
            Application.EnableVisualStyles();
            Application.Run(new App(q));
        }
    }
}
