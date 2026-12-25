using System.ComponentModel;
using System.Diagnostics;
using System.Drawing.Drawing2D;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Text.Json;

namespace PCLink;

record Status(string route, long since, long now, long last, bool busy);

static class Program
{
    [STAThread]
    static void Main()
    {
#if PREVIEW
        // Test build only: draws the window to a picture.
        ApplicationConfiguration.Initialize();
        var now = DateTimeOffset.Now.ToUnixTimeSeconds();
        using (var p = new Popup())
        {
            p.Update(new Status("Home network", now - 3600, now, now - 60, false), Color.FromArgb(40, 180, 80), true);
            p.Show();
            Application.DoEvents();
            using var b = new Bitmap(p.Width, p.Height);
            p.DrawToBitmap(b, new Rectangle(Point.Empty, p.Size));
            b.Save(Path.Combine(AppContext.BaseDirectory, "preview.png"));
        }
        return;
#else
        using var mutex = new Mutex(true, "PCLink.Tray", out var first);
        if (!first) return;
        ApplicationConfiguration.Initialize();
        Application.Run(new Tray());
#endif
    }
}

class Tray : ApplicationContext
{
    // The Mac writes this file every 2 seconds over its signed-in connection.
    static readonly string StatusFile = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PCLink", "mac.json");

    readonly NotifyIcon icon = new();
    readonly Popup popup = new();
    readonly System.Windows.Forms.Timer timer = new() { Interval = 1000 };
    readonly Dictionary<Color, Icon> icons = new();
    Status? last;
    bool? announced;
    DateTime popupHidden;

    public Tray()
    {
        var menu = new ContextMenuStrip();
        menu.Items.Add("Show status", null, (_, _) => popup.ShowNearTray());
        menu.Items.Add("Exit", null, (_, _) => { icon.Visible = false; Application.Exit(); });
        icon.ContextMenuStrip = menu;
        icon.MouseClick += (_, e) =>
        {
            // Clicking the icon first hides the popup, so do not reopen it straight away.
            if (e.Button == MouseButtons.Left && (DateTime.Now - popupHidden).TotalMilliseconds > 300) popup.ShowNearTray();
        };
        popup.VisibleChanged += (_, _) => { if (!popup.Visible) popupHidden = DateTime.Now; };
        timer.Tick += (_, _) => Refresh();
        Refresh();
        icon.Visible = true;
        timer.Start();
    }

    void Refresh()
    {
        try { last = JsonSerializer.Deserialize<Status>(File.ReadAllText(StatusFile)) ?? last; }
        catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { }

        var s = last != null && DateTimeOffset.Now.ToUnixTimeSeconds() - last.now < 10 ? last : null;
        var allowed = IPGlobalProperties.GetIPGlobalProperties().GetActiveTcpListeners().Any(l => l.Port == 22);
        var color = s == null ? Color.FromArgb(220, 60, 50)
            : s.route == "Tailscale" ? Color.FromArgb(40, 120, 240) : Color.FromArgb(40, 180, 80);
        icon.Icon = DotIcon(color);
        icon.Text = s == null ? "Mac not connected" : $"Mac connected ({s.route})";
        popup.Update(s, color, allowed);

        var up = s != null;
        if (announced != up && (up || announced != null))
            icon.ShowBalloonTip(3000, up ? "Mac connected" : "Mac disconnected", up ? $"Via {s!.route}" : "The connection was closed.", ToolTipIcon.Info);
        announced = up;
    }

    Icon DotIcon(Color c)
    {
        if (icons.TryGetValue(c, out var i)) return i;
        using var bmp = new Bitmap(32, 32);
        using (var g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using var b = new SolidBrush(c);
            g.FillEllipse(b, 3, 3, 26, 26);
        }
        return icons[c] = Icon.FromHandle(bmp.GetHicon());
    }
}

class Popup : Form
{
    readonly Label title = new() { AutoSize = true, Font = new Font("Segoe UI Semibold", 12) };
    readonly Label detail = new() { AutoSize = true, Font = new Font("Segoe UI", 9.5f), ForeColor = Color.DimGray };
    readonly Button button = new() { AutoSize = true, FlatStyle = FlatStyle.System };
    bool allowed = true;

    public Popup()
    {
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        BackColor = Color.White;
        AutoScaleMode = AutoScaleMode.Dpi;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        var panel = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, AutoSize = true, WrapContents = false, Padding = new Padding(14), MinimumSize = new Size(290, 0) };
        detail.Margin = new Padding(3, 6, 3, 10);
        using var art = typeof(Popup).Assembly.GetManifestResourceStream("PCLink.ico")!;
        using var appIcon = new Icon(art, 64, 64);
        var picture = new PictureBox { Image = appIcon.ToBitmap(), SizeMode = PictureBoxSizeMode.Zoom, Size = new Size(48, 48) };
        panel.Controls.AddRange([picture, title, detail, button]);
        Controls.Add(panel);
        button.Click += (_, _) => Toggle();
        Deactivate += (_, _) => Hide();
        _ = Handle;
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        var round = 2;
        DwmSetWindowAttribute(Handle, 33, ref round, sizeof(int));
    }

    public void Update(Status? s, Color color, bool isAllowed)
    {
        allowed = isAllowed;
        title.Text = (s == null ? "●  Mac not connected" : "●  Mac connected");
        title.ForeColor = color;
        detail.Text = s != null
            ? $"Since {Time(s.since)} · {s.route}\n" + (s.busy ? "Working on this PC now" : s.last == 0 ? "Idle" : $"Last command: {Time(s.last)}")
            : allowed ? "Waiting for the Mac." : "Connections are switched off.";
        button.Text = allowed ? "Disconnect" : "Allow connections";
    }

    static string Time(long unix) => DateTimeOffset.FromUnixTimeSeconds(unix).LocalDateTime.ToString("HH:mm");

    public void ShowNearTray()
    {
        Show();
        var area = Screen.PrimaryScreen!.WorkingArea;
        Location = new Point(area.Right - Width - 12, area.Bottom - Height - 12);
        Activate();
    }

    // Really closes the door: stops the SSH service and every open session. Windows asks for permission.
    void Toggle()
    {
        var script = allowed ? "Stop-Service sshd -Force; Get-Process sshd* -ErrorAction SilentlyContinue | Stop-Process -Force" : "Start-Service sshd";
        try
        {
            Process.Start(new ProcessStartInfo("powershell.exe", $"-NoProfile -WindowStyle Hidden -Command \"{script}\"") { UseShellExecute = true, Verb = "runas", WindowStyle = ProcessWindowStyle.Hidden });
        }
        catch (Win32Exception) { /* permission was declined */ }
    }

    [DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
}
