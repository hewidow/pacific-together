// Pacific Together launcher. C# 5 (the .NET Framework csc every Windows has), WinForms, no dependencies.
// Install logic stays in install.ps1; this app only drives it and shows the bundled texts. A release is a zip: this exe next to
// install.ps1, the docs and game/. No embedded payload: Defender flagged the 0.9.0 exe that unpacked DLLs (Wacatac.C!ml).
// Test flags: --shot <png> [--tab 0-4] [--scale 1.5] [--lang en|zh] renders the window to a PNG and exits.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

[assembly: System.Reflection.AssemblyTitle("Pacific Together launcher")]
[assembly: System.Reflection.AssemblyProduct("Pacific Together")]
[assembly: System.Reflection.AssemblyDescription("Installs the Pacific Together co-op mod for Pacific Drive")]
[assembly: System.Reflection.AssemblyVersion("0.9.7.1")]

static class Pal
{
    public static readonly Color Bg = Color.FromArgb(0x12, 0x17, 0x1A), Panel = Color.FromArgb(0x1A, 0x21, 0x25),
        Edge = Color.FromArgb(0x35, 0x42, 0x46), Text = Color.FromArgb(0xE2, 0xDD, 0xCC), Dim = Color.FromArgb(0x95, 0xA3, 0xA0),
        Teal = Color.FromArgb(0x5C, 0xB5, 0xAC), Amber = Color.FromArgb(0xE6, 0xAE, 0x3E), Rust = Color.FromArgb(0xD0, 0x6A, 0x45);
}

static class Loc
{
    public static string Lang = "en";
    public static bool Zh { get { return Lang == "zh"; } }
    public static string DocDir { get { return Zh ? @"i18n\zh-CN" : ""; } }
    public static string T(string en, string zh) { return Zh ? zh : en; }
}

static class UI
{
    public static float Px = 1f;     // device pixels per 96-dpi pixel, times the test scale
    public static float Pt = 1f;     // test scale for font sizes (the OS scales points by itself)
    public static int S(int v) { return (int)Math.Round(v * Px); }
    public static Font Head(float pt, bool bold)
    {
        return Loc.Zh
            ? Make("Microsoft YaHei UI", "Microsoft YaHei", pt, bold ? FontStyle.Bold : FontStyle.Regular)
            : Make("Bahnschrift SemiBold", "Segoe UI Semibold", pt, bold ? FontStyle.Bold : FontStyle.Regular);
    }
    public static Font Body(float pt) { return Loc.Zh ? Make("Microsoft YaHei UI", "Microsoft YaHei", pt, FontStyle.Regular) : Make("Segoe UI", "Arial", pt, FontStyle.Regular); }
    public static Font Mono(float pt) { return Make("Consolas", "Courier New", pt, FontStyle.Regular); }
    static Font Make(string a, string b, float pt, FontStyle st)
    {
        var f = new Font(a, pt * Pt, st);
        return f.Name.Equals(a, StringComparison.OrdinalIgnoreCase) ? f : new Font(b, pt * Pt, st);
    }
}

enum Kind { Normal, Primary, Danger, Tab }

static class HotkeyCheck
{
    [DllImport("user32.dll", SetLastError = true)]
    static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);
    [DllImport("user32.dll", SetLastError = true)]
    static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    const int Id = 0x7FFF;
    // 0 = the key can be registered, 1 = another program already registered it globally, 2 = could not check
    public static int Check(IntPtr hwnd, int vk)
    {
        if (!RegisterHotKey(hwnd, Id, 0, (uint)vk)) return Marshal.GetLastWin32Error() == 1409 ? 1 : 2;
        UnregisterHotKey(hwnd, Id);
        return 0;
    }
}

class PtButton : Button
{
    public Kind K = Kind.Normal;
    public bool Selected;
    bool hover, down;
    public PtButton(string text, Kind k)
    {
        K = k; Text = text; FlatStyle = FlatStyle.Flat; UseMnemonic = true;
        Font = k == Kind.Tab ? UI.Head(11.5f, false) : UI.Head(10f, false);
        SetStyle(ControlStyles.Selectable | ControlStyles.UserPaint, true);
        MouseEnter += delegate { hover = true; Invalidate(); };
        MouseLeave += delegate { hover = false; down = false; Invalidate(); };
        MouseDown += delegate { down = true; Invalidate(); };
        MouseUp += delegate { down = false; Invalidate(); };
        GotFocus += delegate { Invalidate(); };
        LostFocus += delegate { Invalidate(); };
        Cursor = Cursors.Hand; AccessibleRole = AccessibleRole.PushButton;
    }
    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics; var r = new Rectangle(0, 0, Width - 1, Height - 1);
        Color fill = Pal.Bg, fg = Pal.Text, border = Pal.Edge;
        if (K == Kind.Primary) { fill = down ? Color.FromArgb(0xB8, 0x86, 0x28) : hover ? Color.FromArgb(0xF2, 0xBD, 0x58) : Pal.Amber; fg = Color.FromArgb(0x1B, 0x14, 0x06); border = fill; }
        else if (K == Kind.Danger) { fg = Pal.Rust; border = Pal.Rust; if (hover) fill = Color.FromArgb(0x2A, 0x1C, 0x18); }
        else if (K == Kind.Tab) { border = Pal.Bg; fg = Selected ? Pal.Amber : hover ? Pal.Text : Pal.Dim; }
        else if (hover) { fill = Pal.Panel; border = Pal.Dim; }
        if (!Enabled) { fg = Color.FromArgb(0x5E, 0x69, 0x68); border = Pal.Edge; if (K == Kind.Primary) fill = Pal.Panel; }
        using (var b = new SolidBrush(fill)) g.FillRectangle(b, 0, 0, Width, Height);
        if (K != Kind.Tab) using (var p = new Pen(border)) g.DrawRectangle(p, r);
        if (K == Kind.Tab && Selected) using (var b = new SolidBrush(Pal.Amber)) g.FillRectangle(b, 0, Height - UI.S(3), Width, UI.S(3));
        var flags = TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | (ShowKeyboardCues ? 0 : TextFormatFlags.HidePrefix);
        TextRenderer.DrawText(g, Text, Font, new Rectangle(0, 0, Width, Height), fg, flags);
        if (Focused && ShowFocusCues) using (var p = new Pen(Pal.Teal, Math.Max(2, UI.S(2)))) g.DrawRectangle(p, UI.S(2), UI.S(2), Width - 1 - UI.S(4), Height - 1 - UI.S(4));
    }
}

class Header : Control
{
    public string Version = "";
    public Header() { SetStyle(ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true); }
    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics; g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        using (var b = new SolidBrush(Pal.Panel)) g.FillRectangle(b, ClientRectangle);
        int pad = UI.S(24);
        using (var f = UI.Head(24f, false))
            TextRenderer.DrawText(g, "PACIFIC TOGETHER", f, new Point(pad, UI.S(10)), Pal.Text, TextFormatFlags.NoPadding);
        using (var f = UI.Body(9f))
            TextRenderer.DrawText(g, Loc.T("TWO-PLAYER CO-OP FOR PACIFIC DRIVE  ·  ONLINE  ·  DEV PREVIEW", "PACIFIC DRIVE 双人联机  ·  在线  ·  开发预览"),
                f, new Point(pad + UI.S(2), UI.S(52)), Pal.Teal, TextFormatFlags.NoPadding);
        using (var f = UI.Mono(9.5f))
        {
            var sz = TextRenderer.MeasureText(g, Version, f);
            var box = new Rectangle(Width - pad - sz.Width - UI.S(16), UI.S(22), sz.Width + UI.S(16), sz.Height + UI.S(8));
            using (var p = new Pen(Pal.Amber, Math.Max(1, UI.S(1)))) g.DrawRectangle(p, box);
            TextRenderer.DrawText(g, Version, f, new Point(box.X + UI.S(8), box.Y + UI.S(4)), Pal.Amber, TextFormatFlags.NoPadding);
        }
        // the road's centre line: dashed amber, the one thing on the screen that is pure Pacific Northwest back road
        using (var p = new Pen(Pal.Amber, Math.Max(2, UI.S(3))) { DashPattern = new float[] { 5f, 3f } })
            g.DrawLine(p, 0, Height - UI.S(4), Width, Height - UI.S(4));
    }
}

class DocView : RichTextBox
{
    public DocView()
    {
        ReadOnly = true; BorderStyle = BorderStyle.None; BackColor = Pal.Panel; ForeColor = Pal.Text; Font = UI.Body(10.5f);
        DetectUrls = false; TabStop = true; ScrollBars = RichTextBoxScrollBars.Vertical;
        LinkClicked += delegate (object s, LinkClickedEventArgs a) { try { Process.Start(a.LinkText); } catch { } };
    }
    void Add(string text, Font f, Color c, int indent, int hang, int before)
    {
        if (before > 0 && TextLength > 0) { SelectionStart = TextLength; SelectionFont = UI.Body(before); AppendText("\n"); }
        int at = TextLength;
        AppendText(text + "\n");
        Select(at, TextLength - at);  // format the finished paragraph; formatting before AppendText lost wrapped lines
        SelectionFont = f; SelectionColor = c; SelectionIndent = indent; SelectionHangingIndent = 0; SelectionBullet = hang > 0; if (hang > 0) BulletIndent = UI.S(12);
        SelectionLength = 0;
    }
    static string Clean(string s)
    {
        s = Regex.Replace(s, @"\[([^\]]+)\]\(([^)]+)\)", "$1 ($2)");
        return s.Replace("**", "").Replace("`", "");
    }
    // minimal markdown: # ## ### headings, "- " bullets, blank-line separated paragraphs
    public void Render(string md)
    {
        Clear(); SuspendLayout();
        var joined = new List<string>();  // hard-wrapped source lines (indented, or plain after plain/bullet text) belong to the line above
        foreach (var raw in md.Replace("\r", "").Split('\n'))
        {
            var l = raw.TrimEnd();
            bool cont = l.Length > 0 && joined.Count > 0 && joined[joined.Count - 1].Length > 0 && !l.StartsWith("#") && !l.StartsWith("- ") && !l.StartsWith("> ");
            if (cont) joined[joined.Count - 1] += " " + l.Trim(); else joined.Add(l);
        }
        foreach (var l in joined)
        {
            if (l.Length == 0) continue;
            if (l.StartsWith("### ")) Add(Clean(l.Substring(4)), UI.Head(11.5f, false), Pal.Teal, 0, 0, 6);
            else if (l.StartsWith("## ")) Add(Clean(l.Substring(3)), UI.Head(15f, false), Pal.Amber, 0, 0, 12);
            else if (l.StartsWith("# ")) Add(Clean(l.Substring(2)), UI.Head(20f, false), Pal.Text, 0, 0, 0);
            else if (l.StartsWith("- ")) Add(Clean(l.Substring(2)), UI.Body(10.5f), Pal.Text, UI.S(22), 1, 0);
            else if (l.StartsWith("> ")) Add(Clean(l.Substring(2)), UI.Body(10f), Pal.Teal, UI.S(14), 0, 0);
            else Add(Clean(l), UI.Body(10.5f), Pal.Dim, 0, 0, 0);
        }
        SelectionStart = 0; ScrollToCaret(); ResumeLayout();
    }
}

class App : Form
{
    static string baseDir = AppDomain.CurrentDomain.BaseDirectory;  // the unzipped package
    static readonly string Data = Path.Combine(Environment.GetEnvironmentVariable("LOCALAPPDATA") ?? "", "PacificTogether");
    static readonly string Archive = Path.Combine(Data, "logs");  // UE4SS.log of earlier runs (the game empties it at every start)
    static readonly string settingsFile = Path.Combine(Environment.GetEnvironmentVariable("APPDATA") ?? "", @"PacificTogether\launcher.txt");  // line 1 folder, 2 IP, 3 host|join, 4 steam|direct, 5-8 key binds, 9 language
    static bool langForced;
    TextBox folder, ip, output;
    TextBox rescueKey, unstickKey, pingKey, healKey;
    Label hotkeyStatus;
    Label[] hotkeyStates;
    RadioButton rHost, rJoin;
    CheckBox throughSteam;
    Label status, versions;
    PtButton install, uninstall, openLogs, collect, browse, saveHotkeys, resetHotkeys, checkHotkeys;
    readonly List<PtButton> tabs = new List<PtButton>();
    readonly List<Control> pages = new List<Control>();
    bool busy;
    int currentTab;
    public bool Restart;
    public int RestartTab;
    ComboBox langBox;
    static readonly string[] BindNames = { "rescue", "unstick", "ping", "heal" };
    static readonly string[] BindDefaults = { "F9", "F8", "MiddleMouseButton", "H" };
    static readonly string[] DigitKeys = { "Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine" };
    static readonly string[] NumPadKeys = { "NumPadZero", "NumPadOne", "NumPadTwo", "NumPadThree", "NumPadFour", "NumPadFive", "NumPadSix", "NumPadSeven", "NumPadEight", "NumPadNine" };
    static readonly Dictionary<string, string> KnownKeys = BuildKnownKeys();
    static readonly Dictionary<string, int> KnownVks = BuildKnownVks();

    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int v, int size);

    static Label Cap(string t) { return new Label { Text = t, AutoSize = true, ForeColor = Pal.Dim, Font = UI.Head(9f, false), Margin = new Padding(0, UI.S(14), 0, UI.S(4)) }; }
    static TextBox Box() { return new TextBox { BackColor = Pal.Bg, ForeColor = Pal.Text, BorderStyle = BorderStyle.FixedSingle, Font = UI.Body(11f), Dock = DockStyle.Fill, Margin = new Padding(0, 0, 0, 0) }; }

    public App(int startTab)
    {
        LoadLanguage();
        Text = "Pacific Together"; BackColor = Pal.Bg; ForeColor = Pal.Text; Font = UI.Body(10f);
        AutoScaleMode = AutoScaleMode.None; StartPosition = FormStartPosition.Manual;
        ClientSize = new Size(UI.S(880), UI.S(660)); MinimumSize = new Size(UI.S(760), UI.S(620));

        var header = new Header { Dock = DockStyle.Top, Height = UI.S(86), Version = "v" + Regex.Replace(BundledVersion() ?? "dev", "^PacificTogether-", "") };
        var tabRow = new FlowLayoutPanel { Dock = DockStyle.Top, Height = UI.S(48), BackColor = Pal.Bg, Padding = new Padding(UI.S(16), UI.S(4), 0, 0), WrapContents = false };
        var foot = new Panel { Dock = DockStyle.Bottom, Height = UI.S(36), BackColor = Pal.Panel };
        versions = new Label { Dock = DockStyle.Fill, ForeColor = Pal.Dim, Font = Loc.Zh ? UI.Body(9f) : UI.Mono(8.5f), TextAlign = ContentAlignment.MiddleLeft, Padding = new Padding(UI.S(20), 0, 0, 0), AutoEllipsis = true };
        var footRow = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 1, BackColor = Pal.Panel, Margin = new Padding(0) };
        footRow.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        footRow.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        var langPanel = new FlowLayoutPanel { AutoSize = true, WrapContents = false, BackColor = Pal.Panel, Margin = new Padding(0), Padding = new Padding(0) };
        var langLabel = new Label { Text = Loc.T("Language:", "语言："), AutoSize = true, ForeColor = Pal.Dim, Font = UI.Body(9f), Margin = new Padding(0, UI.S(7), UI.S(6), 0) };
        langBox = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, FlatStyle = FlatStyle.Flat, BackColor = Pal.Bg, ForeColor = Pal.Text, Font = UI.Body(9f), Width = UI.S(96), DrawMode = DrawMode.OwnerDrawFixed, IntegralHeight = false, Margin = new Padding(0, UI.S(3), UI.S(14), 0) };
        langBox.Items.Add("English"); langBox.Items.Add("中文");
        langBox.SelectedIndex = Loc.Zh ? 1 : 0;
        langBox.DrawItem += LangDraw;
        langBox.SelectedIndexChanged += delegate { ChangeLanguage(langBox.SelectedIndex == 1 ? "zh" : "en"); };
        langPanel.Controls.Add(langLabel); langPanel.Controls.Add(langBox);
        footRow.Controls.Add(versions, 0, 0); footRow.Controls.Add(langPanel, 1, 0);
        foot.Controls.Add(footRow);
        var body = new Panel { Dock = DockStyle.Fill, Padding = new Padding(UI.S(24), UI.S(8), UI.S(24), UI.S(8)) };

        pages.Add(BuildPlay());
        var news = new DocView(); pages.Add(news);
        var limits = new DocView(); pages.Add(limits);
        var guide = new DocView(); pages.Add(guide);
        pages.Add(BuildHotkeys());
        news.Render(Doc("CHANGELOG.md", "CHANGELOG.zh.md"));
        limits.Render(LimitsMarkdown());
        guide.Render(Doc("GUIDE.md", "GUIDE.zh.md"));

        string[] names = Loc.Zh
            ? new[] { "游戏", "更新内容", "已知限制", "测试指南", "热键" }
            : new[] { "&Play", "What's &new", "&Known limitations", "Playtester &guide", "&Hotkeys" };
        int[] widths = { 80, 130, 190, 170, 100 };
        for (int i = 0; i < names.Length; i++)
        {
            int idx = i;
            var t = new PtButton(names[i], Kind.Tab) { Size = new Size(UI.S(widths[i]), UI.S(40)), Margin = new Padding(0, 0, UI.S(8), 0) };
            t.Click += delegate { ShowTab(idx); };
            tabs.Add(t); tabRow.Controls.Add(t);
            pages[i].Dock = DockStyle.Fill; body.Controls.Add(pages[i]);
        }
        Controls.Add(body); Controls.Add(tabRow); Controls.Add(header); Controls.Add(foot);
        AcceptButton = null;

        var wa = Screen.PrimaryScreen.WorkingArea;  // never taller than the screen at high scaling
        ClientSize = new Size(Math.Min(ClientSize.Width, wa.Width - UI.S(40)), Math.Min(ClientSize.Height, wa.Height - UI.S(80)));
        MinimumSize = new Size(Math.Min(MinimumSize.Width, Width), Math.Min(MinimumSize.Height, Height));
        Location = new Point(wa.Left + Math.Max(0, (wa.Width - Width) / 2), wa.Top + Math.Max(0, (wa.Height - Height) / 2));
        LoadSettings(); ShowTab(startTab); Refresh2();
        Shown += delegate { install.Focus(); if (currentTab == 4) UpdateHotkeyCheck(); };
        // while the launcher is open: each time the game has closed, its log is kept (a restart from Steam would empty it)
        bool wasRunning = false;
        var watch = new System.Windows.Forms.Timer { Interval = 5000 };
        watch.Tick += delegate { bool r = GameRunning(); if (wasRunning && !r && GameOk) ArchiveLog(); wasRunning = r; };
        watch.Start();
        folder.TextChanged += delegate { Refresh2(); };
        Load += delegate { int v = 1; try { DwmSetWindowAttribute(Handle, 20, ref v, 4); } catch { } };
    }

    void ShowTab(int i)
    {
        currentTab = i;
        for (int k = 0; k < pages.Count; k++) { pages[k].Visible = k == i; tabs[k].Selected = k == i; tabs[k].Invalidate(); }
        if (i == 4 && IsHandleCreated && hotkeyStates != null) UpdateHotkeyCheck();
    }

    // ---- language ----
    static bool IsLanguage(string v) { v = v.Trim(); return v == "en" || v == "zh"; }
    static void ParseSettings(IList<string> s, out string[] keys, out string lang)
    {
        keys = null; lang = "en";
        if (s == null) return;
        if (s.Count >= 10)
        {
            keys = new[] { s[4].Trim(), s[5].Trim(), s[7].Trim(), s[8].Trim() };
            lang = s[9].Trim() == "zh" ? "zh" : "en";
        }
        else if (s.Count == 9 && IsLanguage(s[8]))
        {
            keys = new[] { s[4].Trim(), s[5].Trim(), s[6].Trim(), s[7].Trim() };
            lang = s[8].Trim();
        }
        else if (s.Count >= 9)
        {
            keys = new[] { s[4].Trim(), s[5].Trim(), s[7].Trim(), s[8].Trim() };
        }
        else if (s.Count >= 8)
        {
            keys = new[] { s[4].Trim(), s[5].Trim(), s[6].Trim(), s[7].Trim() };
        }
        if (keys != null)
        {
            for (int i = 0; i < keys.Length; i++) if (keys[i].Length == 0) { keys = null; break; }
        }
    }
    static string ReadLanguage()
    {
        try
        {
            string[] keys; string lang;
            ParseSettings(File.ReadAllLines(settingsFile), out keys, out lang);
            return lang;
        }
        catch { return "en"; }
    }
    static void LoadLanguage() { if (!langForced) Loc.Lang = ReadLanguage(); }
    public static void ForceLanguage(string l) { Loc.Lang = l == "zh" ? "zh" : "en"; langForced = true; }

    void LangDraw(object s, DrawItemEventArgs e)
    {
        if (e.Index < 0) return;
        bool sel = (e.State & DrawItemState.Selected) == DrawItemState.Selected;
        using (var b = new SolidBrush(sel ? Pal.Panel : Pal.Bg)) e.Graphics.FillRectangle(b, e.Bounds);
        TextRenderer.DrawText(e.Graphics, langBox.Items[e.Index].ToString(), langBox.Font, e.Bounds, Pal.Text, TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.NoPadding);
    }

    void ChangeLanguage(string lang)
    {
        if (busy || lang == Loc.Lang) return;
        Loc.Lang = lang;
        SaveSettings();
        RestartTab = currentTab;
        Restart = true;
        Close();
    }

    Control BuildPlay()
    {
        var t = new TableLayoutPanel { ColumnCount = 1, RowCount = 0, AutoScroll = false };
        t.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        Action<Control, SizeType, float> row = (c, st, h) => { t.RowStyles.Add(new RowStyle(st, h)); t.Controls.Add(c, 0, t.RowCount); t.RowCount++; c.Dock = c is Label ? DockStyle.None : DockStyle.Fill; };

        row(Cap(Loc.T("GAME FOLDER  (THE ONE WITH PENDRIVERPRO IN IT)", "游戏文件夹（包含 PENDRIVERPRO 的那个）")), SizeType.AutoSize, 0);
        var fr = new TableLayoutPanel { ColumnCount = 2, RowCount = 1, Height = UI.S(34), Margin = new Padding(0) };
        fr.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100)); fr.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, UI.S(110)));
        folder = Box(); folder.Margin = new Padding(0, 0, UI.S(8), 0);
        browse = new PtButton(Loc.T("&Browse...", "浏览(&B)..."), Kind.Normal) { Dock = DockStyle.Fill, Margin = new Padding(0) };
        browse.Click += delegate
        {
            using (var d = new FolderBrowserDialog { Description = Loc.T("Select the Pacific Drive folder", "选择 Pacific Drive 文件夹"), SelectedPath = folder.Text })
                if (d.ShowDialog(this) == DialogResult.OK) folder.Text = d.SelectedPath;
        };
        fr.Controls.Add(folder, 0, 0); fr.Controls.Add(browse, 1, 0);
        row(fr, SizeType.Absolute, UI.S(36));
        status = new Label { AutoSize = true, ForeColor = Pal.Dim, Margin = new Padding(0, UI.S(4), 0, 0) };
        row(status, SizeType.AutoSize, 0);

        row(Cap(Loc.T("HOW ARE YOU PLAYING?", "你的游玩方式？")), SizeType.AutoSize, 0);
        rHost = new RadioButton { Text = Loc.T("I am the &host: I load my save and my friend joins me", "我是主机(&H)：我加载存档，朋友加入我"), AutoSize = true, ForeColor = Pal.Text, Checked = true, Margin = new Padding(0, 0, 0, UI.S(6)), Font = UI.Body(10.5f) };
        // both radios share one container so they exclude each other
        var jr = new TableLayoutPanel { ColumnCount = 2, RowCount = 2, Margin = new Padding(0) };
        jr.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize)); jr.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        jr.RowStyles.Add(new RowStyle(SizeType.Absolute, UI.S(32))); jr.RowStyles.Add(new RowStyle(SizeType.Absolute, UI.S(38)));
        rHost.Anchor = AnchorStyles.Left; jr.Controls.Add(rHost, 0, 0); jr.SetColumnSpan(rHost, 2);
        rJoin = new RadioButton { Text = Loc.T("I am the &guest: join host address", "我是客机(&G)：加入主机地址"), AutoSize = true, ForeColor = Pal.Text, Anchor = AnchorStyles.Left, Margin = new Padding(0, 0, UI.S(12), 0), Font = UI.Body(10.5f) };
        ip = Box(); ip.Margin = new Padding(0); ip.Anchor = AnchorStyles.Left | AnchorStyles.Right; ip.Dock = DockStyle.None; ip.Width = UI.S(300);
        jr.Controls.Add(rJoin, 0, 1); jr.Controls.Add(ip, 1, 1);
        row(jr, SizeType.Absolute, UI.S(70));
        rJoin.CheckedChanged += delegate { ip.Enabled = rJoin.Checked; if (rJoin.Checked && !busy) ip.Focus(); };
        ip.Enabled = false;

        throughSteam = new CheckBox { Text = Loc.T("Launch through Steam", "通过 Steam 启动"), AutoSize = true, ForeColor = Pal.Text, Font = UI.Body(10.5f) };
        row(throughSteam, SizeType.Absolute, UI.S(28));

        var bf = new FlowLayoutPanel { Height = UI.S(52), WrapContents = false, Margin = new Padding(0, UI.S(14), 0, 0) };
        install = new PtButton(Loc.T("In&stall && play", "安装并启动(&S)"), Kind.Primary) { Size = new Size(UI.S(190), UI.S(44)), Margin = new Padding(0, 0, UI.S(10), 0) };
        install.Font = UI.Head(12f, false);
        uninstall = new PtButton(Loc.T("&Uninstall", "卸载(&U)"), Kind.Danger) { Size = new Size(UI.S(110), UI.S(44)), Margin = new Padding(0, 0, UI.S(10), 0) };
        openLogs = new PtButton(Loc.T("Open &log folder", "打开日志文件夹(&L)"), Kind.Normal) { Size = new Size(UI.S(150), UI.S(44)), Margin = new Padding(0, 0, UI.S(10), 0) };
        collect = new PtButton(Loc.T("&Copy logs", "复制日志(&C)"), Kind.Normal) { Size = new Size(UI.S(130), UI.S(44)), Margin = new Padding(0) };
        bf.Controls.AddRange(new Control[] { install, uninstall, openLogs, collect });
        row(bf, SizeType.Absolute, UI.S(66));
        install.Click += delegate { DoInstall(); };
        uninstall.Click += delegate { DoUninstall(); };
        openLogs.Click += delegate { OpenLogs(); };
        collect.Click += delegate { CollectLogs(); };

        output = new TextBox { Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Vertical, BackColor = Pal.Panel, ForeColor = Pal.Dim, BorderStyle = BorderStyle.None, Font = UI.Mono(9.5f), Margin = new Padding(0, UI.S(6), 0, 0), Text = Loc.T("Installer output shows up here.", "安装器输出会显示在这里。") };
        row(output, SizeType.Percent, 100);
        t.Dock = DockStyle.Fill;
        return t;
    }

    // ---- hotkeys ----
    static Dictionary<string, string> BuildKnownKeys()
    {
        var d = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        Action<string> add = n => d[n] = n;
        for (int i = 1; i <= 12; i++) add("F" + i);
        for (char c = 'A'; c <= 'Z'; c++) add(c.ToString());
        foreach (var n in DigitKeys) add(n);
        foreach (var n in NumPadKeys) add(n);
        foreach (var n in new[] { "SpaceBar", "Enter", "Tab", "BackSpace", "Insert", "Delete", "Home", "End", "PageUp", "PageDown", "Pause",
            "Up", "Down", "Left", "Right", "LeftShift", "RightShift", "LeftControl", "RightControl", "LeftAlt", "RightAlt",
            "CapsLock", "NumLock", "ScrollLock", "PrintScreen",
            "LeftMouseButton", "RightMouseButton", "MiddleMouseButton", "ThumbMouseButton", "ThumbMouseButton2",
            "MouseScrollUp", "MouseScrollDown" }) add(n);
        return d;
    }

    // Windows virtual-key codes for the keyboard keys a user can bind (mouse keys can't be checked this way)
    static Dictionary<string, int> BuildKnownVks()
    {
        var d = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        for (int i = 1; i <= 12; i++) d["F" + i] = 0x70 + i - 1;
        for (char c = 'A'; c <= 'Z'; c++) d[c.ToString()] = (int)c;
        for (int i = 0; i < DigitKeys.Length; i++) d[DigitKeys[i]] = 0x30 + i;
        for (int i = 0; i < NumPadKeys.Length; i++) d[NumPadKeys[i]] = 0x60 + i;
        d["SpaceBar"] = 0x20; d["Enter"] = 0x0D; d["Tab"] = 0x09; d["BackSpace"] = 0x08;
        d["Insert"] = 0x2D; d["Delete"] = 0x2E; d["Home"] = 0x24; d["End"] = 0x23;
        d["PageUp"] = 0x21; d["PageDown"] = 0x22; d["Pause"] = 0x13;
        d["Up"] = 0x26; d["Down"] = 0x28; d["Left"] = 0x25; d["Right"] = 0x27;
        d["LeftShift"] = 0xA0; d["RightShift"] = 0xA1; d["LeftControl"] = 0xA2; d["RightControl"] = 0xA3;
        d["LeftAlt"] = 0xA4; d["RightAlt"] = 0xA5;
        d["CapsLock"] = 0x14; d["NumLock"] = 0x90; d["ScrollLock"] = 0x91; d["PrintScreen"] = 0x2C;
        return d;
    }

    static int VkOf(string canon) { int v; return KnownVks.TryGetValue(canon, out v) ? v : 0; }

    TextBox[] HotkeyBoxes() { return new[] { rescueKey, unstickKey, pingKey, healKey }; }

    // Check each row without changing the settings: 0 = free, 1 = another program's global hotkey, 2 = can't check.
    int UpdateHotkeyCheck()
    {
        if (hotkeyStates == null) return 0;
        var boxes = HotkeyBoxes();
        var canon = new string[boxes.Length];
        var counts = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        for (int i = 0; i < boxes.Length; i++)
        {
            string c;
            canon[i] = KnownKeys.TryGetValue(boxes[i].Text.Trim(), out c) ? c : null;
            if (canon[i] != null) { int n; counts.TryGetValue(canon[i], out n); counts[canon[i]] = n + 1; }
        }
        int conflicts = 0;
        for (int i = 0; i < boxes.Length; i++)
        {
            var lbl = hotkeyStates[i];
            if (lbl == null) continue;
            string text; Color color;
            if (canon[i] == null) { text = Loc.T("Unknown key", "未知按键"); color = Pal.Rust; }
            else if (counts[canon[i]] > 1) { text = Loc.T("Duplicate key", "重复按键"); color = Pal.Rust; }
            else
            {
                int vk = VkOf(canon[i]);
                if (vk <= 0) { text = Loc.T("Not checked", "不检测"); color = Pal.Dim; }
                else
                {
                    int r;
                    try { r = HotkeyCheck.Check(Handle, vk); } catch { r = 2; }
                    if (r == 0) { text = Loc.T("Available", "可用"); color = Pal.Teal; }
                    else if (r == 1) { text = Loc.T("In use by another program", "已被其他程序占用"); color = Pal.Rust; conflicts++; }
                    else { text = Loc.T("Could not check", "无法检测"); color = Pal.Dim; }
                }
            }
            lbl.Text = text; lbl.ForeColor = color;
        }
        return conflicts;
    }

    static string CaptureName(Keys k)
    {
        if (k >= Keys.A && k <= Keys.Z) return k.ToString();
        if (k >= Keys.D0 && k <= Keys.D9) return DigitKeys[k - Keys.D0];
        if (k >= Keys.NumPad0 && k <= Keys.NumPad9) return NumPadKeys[k - Keys.NumPad0];
        if (k >= Keys.F1 && k <= Keys.F12) return "F" + ((int)k - (int)Keys.F1 + 1);
        switch (k)
        {
            case Keys.Space: return "SpaceBar";
            case Keys.Enter: return "Enter";
            case Keys.Tab: return "Tab";
            case Keys.Back: return "BackSpace";
            case Keys.Insert: return "Insert";
            case Keys.Delete: return "Delete";
            case Keys.Home: return "Home";
            case Keys.End: return "End";
            case Keys.PageUp: return "PageUp";
            case Keys.PageDown: return "PageDown";
            case Keys.Pause: return "Pause";
            case Keys.Up: return "Up";
            case Keys.Down: return "Down";
            case Keys.Left: return "Left";
            case Keys.Right: return "Right";
            case Keys.LShiftKey: case Keys.ShiftKey: return "LeftShift";
            case Keys.RShiftKey: return "RightShift";
            case Keys.LControlKey: case Keys.ControlKey: return "LeftControl";
            case Keys.RControlKey: return "RightControl";
            case Keys.LMenu: case Keys.Menu: return "LeftAlt";
            case Keys.RMenu: return "RightAlt";
            case Keys.CapsLock: return "CapsLock";
            case Keys.NumLock: return "NumLock";
            case Keys.Scroll: return "ScrollLock";
            case Keys.PrintScreen: return "PrintScreen";
        }
        return null;
    }

    static string BindLabel(int i)
    {
        switch (i)
        {
            case 0: return Loc.T("Open the rescue menu", "打开救援菜单");
            case 1: return Loc.T("Unstick controls", "重置控制");
            case 2: return Loc.T("Ping marker", "标记位置");
            default: return Loc.T("Patch up a partner", "治疗搭档");
        }
    }

    string CaptureKey(string what)
    {
        string picked = null;
        using (var dlg = new Form())
        {
            dlg.Text = Loc.T("Press a key", "按一个键"); dlg.ClientSize = new Size(UI.S(440), UI.S(160));
            dlg.StartPosition = FormStartPosition.CenterParent; dlg.BackColor = Pal.Bg; dlg.ForeColor = Pal.Text;
            dlg.FormBorderStyle = FormBorderStyle.FixedDialog; dlg.MaximizeBox = false; dlg.MinimizeBox = false; dlg.ShowInTaskbar = false;
            dlg.KeyPreview = true;
            var lbl = new Label { Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleCenter, Font = UI.Body(11f), ForeColor = Pal.Text,
                Text = Loc.T("Press the key for \"" + what + "\"\nEsc cancels", "请按下“" + what + "”对应的按键\nEsc 取消") };
            dlg.Controls.Add(lbl);
            dlg.KeyDown += delegate(object s, KeyEventArgs e)
            {
                e.Handled = true; e.SuppressKeyPress = true;
                if (e.KeyCode == Keys.Escape) { dlg.DialogResult = DialogResult.Cancel; dlg.Close(); return; }
                string n = CaptureName(e.KeyCode);
                if (n == null) return;
                picked = n; dlg.DialogResult = DialogResult.OK; dlg.Close();
            };
            MouseEventHandler md = delegate(object s, MouseEventArgs e)
            {
                string n = e.Button == MouseButtons.Left ? "LeftMouseButton" : e.Button == MouseButtons.Right ? "RightMouseButton" :
                    e.Button == MouseButtons.Middle ? "MiddleMouseButton" : e.Button == MouseButtons.XButton1 ? "ThumbMouseButton" :
                    e.Button == MouseButtons.XButton2 ? "ThumbMouseButton2" : null;
                if (n == null) return;
                picked = n; dlg.DialogResult = DialogResult.OK; dlg.Close();
            };
            dlg.MouseDown += md; lbl.MouseDown += md;
            dlg.MouseWheel += delegate(object s, MouseEventArgs e) { picked = e.Delta > 0 ? "MouseScrollUp" : "MouseScrollDown"; dlg.DialogResult = DialogResult.OK; dlg.Close(); };
            dlg.ShowDialog(this);
        }
        return picked;
    }

    Control BuildHotkeys()
    {
        var t = new TableLayoutPanel { ColumnCount = 1, RowCount = 0, AutoScroll = false };
        t.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        Action<Control, SizeType, float> row = (c, st, h) => { t.RowStyles.Add(new RowStyle(st, h)); t.Controls.Add(c, 0, t.RowCount); t.RowCount++; c.Dock = c is Label ? DockStyle.None : DockStyle.Fill; };

        row(Cap(Loc.T("HOTKEYS  (THE MOD'S OWN KEYS; RESTART THE GAME AFTER CHANGING THEM)", "热键（模组自身的按键；修改后请重启游戏）")), SizeType.AutoSize, 0);

        var grid = new TableLayoutPanel { ColumnCount = 3, RowCount = 0, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, Margin = new Padding(0, UI.S(4), 0, 0), BackColor = Pal.Bg };
        grid.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        grid.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, UI.S(330)));
        grid.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, UI.S(170)));
        hotkeyStates = new Label[4];
        Func<string, string, TextBox> add = (label, value) =>
        {
            var lbl = new Label { Text = label, AutoSize = true, ForeColor = Pal.Text, Font = UI.Body(10.5f), Anchor = AnchorStyles.Left, Margin = new Padding(0, UI.S(6), UI.S(12), UI.S(6)) };
            var panel = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0, UI.S(4), 0, UI.S(4)), BackColor = Pal.Bg };
            var box = Box(); box.Dock = DockStyle.None; box.Width = UI.S(140); box.Margin = new Padding(0, UI.S(3), UI.S(8), 0); box.Text = value;
            box.LostFocus += delegate { UpdateHotkeyCheck(); };
            var btn = new PtButton(Loc.T("Press a key", "按一个键"), Kind.Normal) { Size = new Size(UI.S(150), UI.S(32)), Margin = new Padding(0) };
            btn.Click += delegate { string k = CaptureKey(label); if (k != null) { box.Text = k; UpdateHotkeyCheck(); } };
            panel.Controls.Add(box); panel.Controls.Add(btn);
            var state = new Label { AutoSize = true, ForeColor = Pal.Dim, Font = UI.Body(9f), Anchor = AnchorStyles.Left, Margin = new Padding(UI.S(8), UI.S(8), 0, UI.S(6)), Text = Loc.T("Checking...", "检测中...") };
            int r = grid.RowCount;
            grid.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            grid.Controls.Add(lbl, 0, r); grid.Controls.Add(panel, 1, r); grid.Controls.Add(state, 2, r); grid.RowCount++;
            hotkeyStates[r] = state;
            return box;
        };
        rescueKey = add(BindLabel(0), BindDefaults[0]);
        unstickKey = add(BindLabel(1), BindDefaults[1]);
        pingKey = add(BindLabel(2), BindDefaults[2]);
        healKey = add(BindLabel(3), BindDefaults[3]);
        row(grid, SizeType.AutoSize, 0);

        var note = new Label { AutoSize = true, ForeColor = Pal.Dim, Font = UI.Body(9.5f), Margin = new Padding(0, UI.S(10), 0, 0),
            Text = Loc.T("Use a UE key name: F1-F12, A-Z, Zero-Nine, End, Home, Insert, SpaceBar, MiddleMouseButton and so on.\nType it or use \"Press a key\". Every action needs its own key. The launcher writes keybinds.txt into the installed mod.\n\"In use by another program\" means another app registered that key as a global hotkey; mouse keys are not checked.",
                "使用 UE 按键名：F1-F12、A-Z、Zero-Nine、End、Home、Insert、SpaceBar、MiddleMouseButton 等。\n可直接输入或点“按一个键”。每个动作需要独立的按键。启动器会把 keybinds.txt 写入已安装的模组。\n“已被其他程序占用”表示该键已被其他程序注册为全局热键；鼠标键不做检测。") };
        row(note, SizeType.AutoSize, 0);

        var bf = new FlowLayoutPanel { Height = UI.S(48), WrapContents = false, Margin = new Padding(0, UI.S(10), 0, 0) };
        saveHotkeys = new PtButton(Loc.T("&Save hotkeys", "保存热键(&S)"), Kind.Primary) { Size = new Size(UI.S(160), UI.S(40)), Margin = new Padding(0, 0, UI.S(10), 0) };
        resetHotkeys = new PtButton(Loc.T("&Reset defaults", "恢复默认(&R)"), Kind.Normal) { Size = new Size(UI.S(160), UI.S(40)), Margin = new Padding(0) };
        checkHotkeys = new PtButton(Loc.T("&Check again", "重新检测(&C)"), Kind.Normal) { Size = new Size(UI.S(140), UI.S(40)), Margin = new Padding(UI.S(10), 0, 0, 0) };
        bf.Controls.Add(saveHotkeys); bf.Controls.Add(resetHotkeys); bf.Controls.Add(checkHotkeys);
        row(bf, SizeType.Absolute, UI.S(58));
        saveHotkeys.Click += delegate { SaveHotkeys(); };
        checkHotkeys.Click += delegate { UpdateHotkeyCheck(); };
        resetHotkeys.Click += delegate
        {
            var boxes = HotkeyBoxes();
            for (int i = 0; i < boxes.Length; i++) boxes[i].Text = BindDefaults[i];
            UpdateHotkeyCheck();
            hotkeyStatus.ForeColor = Pal.Dim; hotkeyStatus.Text = Loc.T("Defaults shown. Save to keep them.", "已填入默认值。保存后生效。");
        };

        hotkeyStatus = new Label { AutoSize = true, ForeColor = Pal.Dim, Font = UI.Body(9.5f), Margin = new Padding(0, UI.S(4), 0, 0), Text = Loc.T("Changing a key here only affects this PC's mod.", "在这里修改按键只影响本机的模组。") };
        row(hotkeyStatus, SizeType.AutoSize, 0);

        t.Dock = DockStyle.Fill;
        return t;
    }

    bool NormalizeHotkeys(out string problem)
    {
        var boxes = HotkeyBoxes();
        var seen = new List<string>();
        for (int i = 0; i < boxes.Length; i++)
        {
            string raw = boxes[i].Text.Trim(), canon;
            if (!KnownKeys.TryGetValue(raw, out canon))
            {
                problem = Loc.T("Unknown key \"" + raw + "\" for \"" + BindLabel(i) + "\". Use a key name like F9, End, H or MiddleMouseButton.",
                    "未知按键“" + raw + "”（用于“" + BindLabel(i) + "”）。请使用 F9、End、H 或 MiddleMouseButton 这样的按键名。");
                return false;
            }
            if (seen.Contains(canon))
            {
                problem = Loc.T("Each action needs its own key: " + canon + " is used more than once.", "每个动作需要独立的按键：" + canon + " 被使用了多次。");
                return false;
            }
            seen.Add(canon); boxes[i].Text = canon;
        }
        problem = null; return true;
    }

    string[] CurrentKeybinds()
    {
        var boxes = HotkeyBoxes();
        var hk = new string[boxes.Length];
        for (int i = 0; i < boxes.Length; i++) hk[i] = boxes[i].Text.Trim();
        return hk;
    }

    string[] ValidatedKeybindsOrSaved()
    {
        var raw = CurrentKeybinds();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var canon = new string[raw.Length];
        bool ok = true;
        for (int i = 0; i < raw.Length; i++)
        {
            string c;
            if (!KnownKeys.TryGetValue(raw[i], out c) || !seen.Add(c)) { ok = false; break; }
            canon[i] = c;
        }
        if (ok) return canon;
        try
        {
            string[] saved; string lang;
            ParseSettings(File.ReadAllLines(settingsFile), out saved, out lang);
            if (saved != null) return saved;
        }
        catch { }
        return LoadKeybindsFile();
    }

    bool WriteKeybinds()
    {
        try
        {
            if (!Directory.Exists(ModDir)) return false;
            var hk = CurrentKeybinds();
            var lines = new List<string> { "# Pacific Together key binds (UE key names). Written by the launcher; restart the game after changing them." };
            for (int i = 0; i < BindNames.Length; i++) lines.Add(BindNames[i] + "=" + hk[i]);
            File.WriteAllLines(KeybindsPath, lines.ToArray(), new UTF8Encoding(false));
            return true;
        }
        catch { return false; }
    }

    string[] LoadKeybindsFile()
    {
        var hk = (string[])BindDefaults.Clone();
        try
        {
            if (!File.Exists(KeybindsPath)) return hk;
            foreach (var line in File.ReadAllLines(KeybindsPath))
            {
                int eq = line.IndexOf('=');
                if (eq <= 0) continue;
                string key = line.Substring(0, eq).Trim(), val = line.Substring(eq + 1).Trim();
                for (int i = 0; i < BindNames.Length; i++)
                    if (key == BindNames[i] && val.Length > 0) hk[i] = val;
            }
        }
        catch { }
        return hk;
    }

    void SaveHotkeys()
    {
        if (busy) return;
        string problem;
        if (!NormalizeHotkeys(out problem)) { hotkeyStatus.ForeColor = Pal.Rust; hotkeyStatus.Text = problem; return; }
        int conflicts = UpdateHotkeyCheck();
        SaveSettings();
        bool wrote = WriteKeybinds();
        if (conflicts > 0)
        {
            hotkeyStatus.ForeColor = Pal.Amber;
            hotkeyStatus.Text = Loc.T("Saved, but " + conflicts + " key(s) are already used by another program. Pick different keys or change that program's hotkey.",
                "已保存，但有 " + conflicts + " 个按键已被其他程序占用。请换一个按键，或修改那个程序的热键。");
        }
        else
        {
            hotkeyStatus.ForeColor = Pal.Teal;
            hotkeyStatus.Text = wrote
                ? Loc.T("Saved to the mod's keybinds.txt. Restart the game to apply.", "已写入模组的 keybinds.txt。重启游戏后生效。")
                : Loc.T("Saved. keybinds.txt will be written when the game is installed or launched from the Play tab.", "已保存。安装或从“游戏”页启动时会写入 keybinds.txt。");
        }
    }

    // ---- paths and versions ----
    string Bin { get { return Path.Combine(folder.Text.Trim(), @"PenDriverPro\Binaries\Win64"); } }
    string ModDir { get { return Path.Combine(Bin, @"ue4ss\Mods\PacificTogether"); } }
    string KeybindsPath { get { return Path.Combine(ModDir, "keybinds.txt"); } }
    string LanguagePath { get { return Path.Combine(ModDir, "language.txt"); } }
    bool WriteLanguage()
    {
        try
        {
            if (!Directory.Exists(ModDir)) return false;
            File.WriteAllText(LanguagePath, Loc.Lang + "\r\n", new UTF8Encoding(false));
            return true;
        }
        catch { return false; }
    }
    string Stamp(string root) { try { return File.ReadAllText(Path.Combine(root, @"ue4ss\Mods\PacificTogether\version.txt")).Trim(); } catch { return null; } }
    string BundledVersion() { return Stamp(Path.Combine(baseDir, "game")) ?? "dev"; }
    bool GameOk { get { return File.Exists(Path.Combine(Bin, "PenDriverPro-Win64-Shipping.exe")); } }

    void Refresh2()
    {
        bool ok = GameOk;
        status.Text = ok ? Loc.T("Pacific Drive found.", "已找到 Pacific Drive。") : Loc.T("No Pacific Drive here. Browse to the folder that contains PenDriverPro.", "这里没有 Pacific Drive。请浏览到包含 PenDriverPro 的文件夹。");
        status.ForeColor = ok ? Pal.Teal : Pal.Rust;
        var inst = ok ? Stamp(Bin) : null;
        var mine = BundledVersion();
        versions.Text = Loc.T("Download: ", "本次下载：") + mine + Loc.T("   Installed: ", "　已安装：") + (inst ?? Loc.T("not installed", "未安装"))
            + (inst != null && inst != mine ? Loc.T(" (update)", "（将更新）") : "");
    }

    string ReadFile(string name, string missing) { try { return File.ReadAllText(Path.Combine(baseDir, name), Encoding.UTF8); } catch { return missing; } }
    string Doc(string en, string legacyZh)
    {
        if (!Loc.Zh) return ReadFile(en, Loc.T(en + " is missing next to the app.", "应用旁边缺少 " + en + "。"));
        var localized = ReadFile(Path.Combine(Loc.DocDir, en), null);
        if (localized != null) return localized;
        if (!string.IsNullOrEmpty(legacyZh))
        {
            var legacy = ReadFile(legacyZh, null);
            if (legacy != null) return legacy;
        }
        return ReadFile(en, "应用旁边缺少 " + Path.Combine(Loc.DocDir, en) + " / " + en + "。");
    }

    static void AppendSection(StringBuilder sb, string[] lines, int start, int end)
    {
        for (int i = start; i < end; i++)
        {
            var l = lines[i];
            if (l.Trim().Length == 0) continue;
            if (l.StartsWith("- ")) sb.Append("\n").Append(l);
            else if (l.StartsWith(" ")) sb.Append(" ").Append(l.Trim());
            else sb.Append("\n## ").Append(l);
        }
    }

    // source of truth stays README.txt (and i18n\zh-CN\README.txt): render its Known issues and Features sections as Markdown
    string LimitsMarkdown()
    {
        var txt = Doc("README.txt", "README.zh.txt");
        if (txt == null || txt.StartsWith("README.txt is missing") || txt.StartsWith("应用旁边缺少 "))
            return txt ?? Loc.T("README.txt is missing next to the app.", "应用旁边缺少 README.txt。");
        var lines = txt.Replace("\r", "").Split('\n');
        var sb = new StringBuilder("# " + Loc.T("Known limitations", "已知限制") + "\n");
        string knownH = Loc.T("Known issues", "已知问题"), nextH = Loc.T("When something breaks", "出问题时");
        string featH = Loc.T("Features", "功能"), instH = Loc.T("Install", "安装");
        int k0 = Array.FindIndex(lines, l => l.Trim() == knownH);
        int k1 = k0 >= 0 ? Array.FindIndex(lines, k0 + 1, l => l.Trim() == nextH) : -1;
        int f0 = Array.FindIndex(lines, l => l.Trim() == featH);
        int f1 = f0 >= 0 ? Array.FindIndex(lines, f0 + 1, l => l.Trim() == instH) : -1;
        if (k0 >= 0)
        {
            AppendSection(sb, lines, k0, k1 > k0 ? k1 : lines.Length);
            if (f0 >= 0 && f1 > f0) AppendSection(sb, lines, f0, f1);
            return sb.ToString();
        }
        int a = Array.FindIndex(lines, l => l.StartsWith("What works")), b = Array.FindIndex(lines, l => l.StartsWith("Install and start"));
        if (a >= 0 && b > a) { AppendSection(sb, lines, a, b); return sb.ToString(); }
        return string.Join("\n", lines);
    }

    // ---- settings ----
    void LoadSettings()
    {
        var s = new List<string>();
        try { s.AddRange(File.ReadAllLines(settingsFile)); } catch { }
        while (s.Count < 4) s.Add("");
        folder.Text = s[0].Length > 0 ? s[0] : FindGame();
        ip.Text = s[1];
        throughSteam.Checked = s[3] == "steam";
        if (s[2] == "join" || (s[2] == "" && s[1] != "")) rJoin.Checked = true;
        // older launcher.txt: [folder, IP, mode, launch, rescue, unstick, unstick2, ping, heal, language] (10 lines)
        // or without the language line (9 lines ending in a key). New: [.., rescue, unstick, ping, heal, language] (9 lines).
        string[] hk; string lang;
        ParseSettings(s, out hk, out lang);
        if (hk == null) hk = LoadKeybindsFile();
        else for (int i = 0; i < hk.Length; i++) { string canon; hk[i] = KnownKeys.TryGetValue(hk[i], out canon) ? canon : BindDefaults[i]; }
        var boxes = HotkeyBoxes();
        for (int i = 0; i < boxes.Length; i++) boxes[i].Text = hk[i];
    }
    void SaveSettings()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(settingsFile));
            var lines = new List<string> { folder.Text.Trim(), ip.Text.Trim(), rJoin.Checked ? "join" : "host", throughSteam.Checked ? "steam" : "direct" };
            lines.AddRange(ValidatedKeybindsOrSaved());
            lines.Add(Loc.Lang);
            File.WriteAllLines(settingsFile, lines.ToArray());
            WriteLanguage();
        }
        catch { }
    }
    string FindGame()
    {
        var script = Path.Combine(baseDir, "install.ps1");
        if (!File.Exists(script)) return "";
        var o = new StringBuilder();
        try { Run(script, "-Find", l => o.AppendLine(l), true); } catch { }
        return o.ToString().Trim().Split('\n').Last().Trim();
    }

    // ---- install.ps1 ----
    int Run(string script, string args, Action<string> line, bool wait)
    {
        var psi = new ProcessStartInfo("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -File \"" + script + "\" " + args)
        { UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true, StandardOutputEncoding = Encoding.UTF8, WorkingDirectory = baseDir };
        using (var p = Process.Start(psi))
        {
            DataReceivedEventHandler h = (s, e) => { if (e.Data != null) line(e.Data); };
            p.OutputDataReceived += h; p.ErrorDataReceived += h;
            p.BeginOutputReadLine(); p.BeginErrorReadLine(); p.WaitForExit();
            return p.ExitCode;
        }
    }

    void Log(string s) { if (output.InvokeRequired) { output.BeginInvoke(new Action<string>(Log), s); return; } output.AppendText(s + "\r\n"); }

    void SetBusy(bool b)
    {
        busy = b; UseWaitCursor = b;
        foreach (var c in new Control[] { install, uninstall, collect, browse, saveHotkeys, resetHotkeys, checkHotkeys, langBox })
            if (c != null) c.Enabled = !b;
    }

    static readonly Regex AddrOk = new Regex(@"^[A-Za-z0-9.:\-\[\]]{1,253}$");

    void Execute(string extra, string doneOk, bool launch)
    {
        var script = Path.Combine(baseDir, "install.ps1");
        if (!File.Exists(script)) { Fail(Loc.T("Installer files are missing. Extract the whole Pacific Together zip to a folder and start PacificTogether.exe from there.", "安装器文件缺失。请把整个 Pacific Together 压缩包解压到文件夹后，从那里启动 PacificTogether.exe。")); return; }
        if (!GameOk) { Fail(Loc.T("Pick the folder that contains PenDriverPro first.", "请先选择包含 PenDriverPro 的文件夹。")); return; }
        output.Clear(); SetBusy(true);
        var path = folder.Text.Trim();
        ThreadPool.QueueUserWorkItem(delegate
        {
            int code = -1;
            try { code = Run(script, "-GameDir \"" + path + "\" " + extra, Log, true); } catch (Exception ex) { Log("ERROR: " + ex.Message); }
            BeginInvoke(new Action(delegate
            {
                SetBusy(false); Refresh2();
                if (code != 0) { Fail(Loc.T("The installer stopped. Read its message in the box below.", "安装器已停止。请查看下方文本框中的信息。")); return; }
                if (launch) { WriteKeybinds(); WriteLanguage(); }
                Log(doneOk);
                if (launch) StartGame();
            }));
        });
    }

    void Fail(string m) { MessageBox.Show(this, m, "Pacific Together", MessageBoxButtons.OK, MessageBoxIcon.Error); }

    // Direct launch always uses the selected copy, even when Steam is installed.
    static string SteamExe()
    {
        try { var v = Microsoft.Win32.Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam", "SteamExe", null) as string; return v != null && File.Exists(v) ? v : null; }
        catch { return null; }
    }
    static ProcessStartInfo GameStartInfo(string bin, bool useSteam)
    {
        if (!useSteam) return new ProcessStartInfo(Path.Combine(bin, "PenDriverPro-Win64-Shipping.exe")) { WorkingDirectory = bin };
        var steam = SteamExe();
        if (steam == null) throw new InvalidOperationException(Loc.T("Steam was not found. Disable 'Launch through Steam' to start the selected copy directly.", "未找到 Steam。请关闭“通过 Steam 启动”，直接启动所选的游戏副本。"));
        return new ProcessStartInfo(steam, "-applaunch 1458140") { WorkingDirectory = Path.GetDirectoryName(steam) };
    }
    void StartGame()
    {
        ArchiveLog();
        try
        {
            Process.Start(GameStartInfo(Bin, throughSteam.Checked));
            Log(throughSteam.Checked ? Loc.T("Starting Pacific Drive through Steam.", "正在通过 Steam 启动 Pacific Drive。") : Loc.T("Starting the selected Pacific Drive copy directly.", "正在直接启动所选的 Pacific Drive 副本。"));
        }
        catch (Exception ex) { Fail(Loc.T("Could not start the game: ", "无法启动游戏：") + ex.Message); }
    }

    static bool GameRunning() { return Process.GetProcessesByName("PenDriverPro-Win64-Shipping").Length > 0; }
    // keeps a copy of UE4SS.log named after its last write (the game empties it at the next start); the newest 30 are kept
    void ArchiveLog()
    {
        try
        {
            var log = Path.Combine(Bin, @"ue4ss\UE4SS.log");
            if (!File.Exists(log) || new FileInfo(log).Length == 0) return;
            Directory.CreateDirectory(Archive);
            var dst = Path.Combine(Archive, "UE4SS-" + File.GetLastWriteTime(log).ToString("yyyyMMdd-HHmmss") + ".log");
            if (!File.Exists(dst)) CopyShared(log, dst);
            foreach (var old in new DirectoryInfo(Archive).GetFiles("UE4SS-*.log").OrderByDescending(f => f.Name).Skip(30)) old.Delete();
        }
        catch { }
    }

    void DoInstall()
    {
        var addr = ip.Text.Trim();
        if (rJoin.Checked && !AddrOk.IsMatch(addr)) { Fail(Loc.T("Type the host's address (for example 100.64.1.2) in the Join box.", "请在加入地址框中输入主机地址（例如 100.64.1.2）。")); ip.Focus(); return; }
        string problem;
        if (!NormalizeHotkeys(out problem)) { Fail(problem); ShowTab(4); return; }
        SaveSettings();
        Execute(rJoin.Checked ? "-Join \"" + addr + "\"" : "", Loc.T("Done.", "完成。"), true);
    }

    void DoUninstall()
    {
        if (MessageBox.Show(this, Loc.T("Remove UE4SS and the mod from this game folder?\nThis deletes the whole ue4ss folder, including other UE4SS mods. Your saves are not touched.",
                "要从这个游戏文件夹移除 UE4SS 和模组吗？\n这会删除整个 ue4ss 文件夹，包括其他 UE4SS 模组。你的存档不会受影响。"),
            Loc.T("Uninstall", "卸载"), MessageBoxButtons.OKCancel, MessageBoxIcon.Warning) != DialogResult.OK) return;
        Execute("-Uninstall", Loc.T("Done.", "完成。"), false);
    }

    // ---- logs ----
    void OpenLogs()
    {
        var d = Path.Combine(Bin, "ue4ss");
        if (!Directory.Exists(d)) { Fail(Loc.T("Nothing installed in this game folder yet, so there are no logs.", "这个游戏文件夹中还什么都没安装，所以没有日志。")); return; }
        Process.Start("explorer.exe", "\"" + d + "\"");
    }

    static void CopyShared(string src, string dst)
    {
        using (var i = new FileStream(src, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
        using (var o = new FileStream(dst, FileMode.Create)) i.CopyTo(o);
    }

    // Copy logs: everything a bug report needs from this PC in one Desktop zip (list.txt says what is in it):
    //   ue4ss/     UE4SS.log now, the launcher's copies of earlier runs, the mod's own run-01..10 logs (every run, however started),
    //              version, join address, performance check results, UE4SS settings
    //   engine/    the game's own logs of the last 7 days (PenDriverPro.log and its per-run backups)
    //   crashes/   crash folders of the last 7 days: our marker, the engine's native call stack, its log
    //   saves/     each slot's current save, backups of the last 2 days, the guest backpack side files, game settings
    //   system.txt OS, CPU, GPU, memory, game exe check, Steam, launcher version
    void CollectLogs()
    {
        var tmp = Path.Combine(Path.GetTempPath(), "PacificTogether-logs-" + Guid.NewGuid().ToString("N"));
        var list = new StringBuilder();
        try
        {
            if (!GameRunning()) ArchiveLog();
            Directory.CreateDirectory(tmp);
            int n = 0;
            Action<string, string> take = (src, rel) =>
            {
                try
                {
                    if (!File.Exists(src)) return;
                    var dst = Path.Combine(tmp, rel);
                    Directory.CreateDirectory(Path.GetDirectoryName(dst));
                    CopyShared(src, dst); n++;
                    list.AppendLine(string.Format("{0,10:N0}  {1:yyyy-MM-dd HH:mm}  {2}", new FileInfo(src).Length, File.GetLastWriteTime(src), rel));
                }
                catch (Exception ex) { list.AppendLine("  (could not copy " + rel + ": " + ex.Message + ")"); }
            };
            var week = DateTime.Now.AddDays(-7);
            var mod = Path.Combine(Bin, @"ue4ss\Mods\PacificTogether");
            take(Path.Combine(Bin, @"ue4ss\UE4SS.log"), @"ue4ss\UE4SS.log");
            if (Directory.Exists(Archive)) foreach (var f in Directory.GetFiles(Archive, "UE4SS-*.log")) take(f, @"ue4ss\earlier\" + Path.GetFileName(f));
            if (Directory.Exists(mod))
                foreach (var f in Directory.GetFiles(mod).Where(f => Regex.IsMatch(Path.GetFileName(f), @"^(run-\d+\.log|runs\.txt|version\.txt|join\.txt|performance\.txt|keybinds\.txt|language\.txt)$")))
                    take(f, @"ue4ss\" + Path.GetFileName(f));
            take(Path.Combine(Bin, @"ue4ss\UE4SS-settings.ini"), @"ue4ss\UE4SS-settings.ini");

            var saved = Path.Combine(Environment.GetEnvironmentVariable("LOCALAPPDATA") ?? "", @"PenDriverPro\Saved");
            var logs = Path.Combine(saved, "Logs");
            if (Directory.Exists(logs)) foreach (var f in Directory.GetFiles(logs, "*.log").Where(f => File.GetLastWriteTime(f) > week)) take(f, @"engine\" + Path.GetFileName(f));
            var crashes = Path.Combine(saved, "Crashes");
            if (Directory.Exists(crashes))
                foreach (var d in Directory.GetDirectories(crashes).Where(d => Directory.GetLastWriteTime(d) > week))
                    foreach (var f in Directory.GetFiles(d).Where(f => Regex.IsMatch(Path.GetFileName(f), @"(\.txt|\.xml|\.log|\.runtime-xml)$", RegexOptions.IgnoreCase)))
                        take(f, @"crashes\" + Path.GetFileName(d) + @"\" + Path.GetFileName(f));
            var saves = Path.Combine(saved, "SaveGames");
            if (Directory.Exists(saves))
                foreach (var f in Directory.GetFiles(saves, "*.sav").Where(f => !Path.GetFileName(f).Contains("-backup-") || File.GetLastWriteTime(f) > DateTime.Now.AddDays(-2)))
                    take(f, @"saves\" + Path.GetFileName(f));
            var side = Path.Combine(folder.Text.Trim(), @"PenDriverPro\Saved\SaveGames");  // backpack.lua's side files (guest backpacks per host slot)
            if (Directory.Exists(side)) foreach (var f in Directory.GetFiles(side, "*.pt-*.txt")) take(f, @"saves\side\" + Path.GetFileName(f));
            take(Path.Combine(saved, @"Config\Windows\GameUserSettings.ini"), @"saves\GameUserSettings.ini");

            File.WriteAllText(Path.Combine(tmp, "system.txt"), SystemInfo());
            if (n == 0) { Fail(Loc.T("No logs found yet. Start the game once with the mod installed.", "还没有找到日志。请先安装模组并启动一次游戏。")); return; }
            File.WriteAllText(Path.Combine(tmp, "list.txt"), "Copied " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "\r\n" + list);
            var desk = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
            var zip = Path.Combine(desk, "PacificTogether-logs-" + DateTime.Now.ToString("yyyyMMdd-HHmmss") + ".zip");
            ZipFile.CreateFromDirectory(tmp, zip, CompressionLevel.Optimal, false);
            Log(string.Format(Loc.T("{0} files saved to {1} ({2:N1} MB)", "{0} 个文件已保存到 {1}（{2:N1} MB）"), n, zip, new FileInfo(zip).Length / 1048576.0));
            Process.Start("explorer.exe", "/select,\"" + zip + "\"");
        }
        catch (Exception ex) { Fail(Loc.T("Could not copy logs: ", "无法复制日志：") + ex.Message); }
        finally { try { Directory.Delete(tmp, true); } catch { } }
    }

    string SystemInfo()
    {
        var s = new StringBuilder();
        Action<string, string, string> wmi = (label, cls, props) =>
        {
            try
            {
                using (var q = new System.Management.ManagementObjectSearcher("SELECT " + props + " FROM " + cls))
                    foreach (System.Management.ManagementObject o in q.Get())
                        s.AppendLine(label + ": " + string.Join("  ", props.Split(',').Select(p => p.Trim() + "=" + o[p.Trim()])));
            }
            catch (Exception ex) { s.AppendLine(label + ": ? (" + ex.Message + ")"); }
        };
        s.AppendLine("Launcher: " + BundledVersion() + "   installed: " + (Stamp(Bin) ?? "not installed"));
        wmi("OS", "Win32_OperatingSystem", "Caption, Version, OSArchitecture");
        wmi("CPU", "Win32_Processor", "Name, NumberOfCores, NumberOfLogicalProcessors");
        wmi("Memory", "Win32_ComputerSystem", "TotalPhysicalMemory");
        wmi("GPU", "Win32_VideoController", "Name, DriverVersion, CurrentHorizontalResolution, CurrentVerticalResolution, CurrentRefreshRate");
        s.AppendLine("Screens: " + string.Join(", ", Screen.AllScreens.Select(x => x.Bounds.Width + "x" + x.Bounds.Height + (x.Primary ? " primary" : ""))));
        s.AppendLine("Steam: " + (SteamExe() ?? "not found") + "   game running: " + GameRunning());
        var exe = Path.Combine(Bin, "PenDriverPro-Win64-Shipping.exe");
        try
        {
            using (var sha = System.Security.Cryptography.SHA256.Create()) using (var f = File.OpenRead(exe))
            {
                var h = BitConverter.ToString(sha.ComputeHash(f)).Replace("-", "");
                s.AppendLine("Game exe SHA-256: " + h + (h == "568BB63476C6DE5FC2B1878572A655DD631DD25BB44FE304E3D96A51F6B98F7E" ? " (the tested build)" : " (NOT the tested build)"));
            }
        }
        catch (Exception ex) { s.AppendLine("Game exe: ? (" + ex.Message + ")"); }
        s.AppendLine("Game folder: " + folder.Text.Trim());
        return s.ToString();
    }

    // ---- entry ----
    [STAThread]
    static void Main(string[] a)
    {
        string shot = null, lang = null; int tab = 0; float scale = 1f; bool doCollect = false;
        for (int i = 0; i < a.Length; i++)
        {
            if (a[i] == "--shot" && i + 1 < a.Length) shot = a[++i];
            else if (a[i] == "--tab" && i + 1 < a.Length) tab = int.Parse(a[++i]);
            else if (a[i] == "--collect") doCollect = true;
            else if (a[i] == "--scale" && i + 1 < a.Length) scale = float.Parse(a[++i], System.Globalization.CultureInfo.InvariantCulture);
            else if (a[i] == "--lang" && i + 1 < a.Length) lang = a[++i];
        }
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        using (var g = Graphics.FromHwnd(IntPtr.Zero)) UI.Px = g.DpiX / 96f * scale;
        UI.Pt = scale;
        if (lang != null) App.ForceLanguage(lang);
        while (true)
        {
            var f = new App(tab);
            string shotPath = shot;
            if (doCollect) f.Shown += delegate { f.collect.PerformClick(); f.Close(); };  // test hook
            if (shotPath != null)
            {
                f.Shown += delegate
                {
                    var t = new System.Windows.Forms.Timer { Interval = 600 };
                    t.Tick += delegate
                    {
                        t.Stop();
                        using (var bmp = new Bitmap(f.Width, f.Height))
                        {
                            using (var g = Graphics.FromImage(bmp)) g.CopyFromScreen(f.Left, f.Top, 0, 0, f.Size);
                            bmp.Save(shotPath, System.Drawing.Imaging.ImageFormat.Png);
                        }
                        f.Close();
                    };
                    t.Start();
                };
            }
            Application.Run(f);
            if (!f.Restart) break;
            tab = f.RestartTab;
            shot = null; doCollect = false;
        }
    }
}
