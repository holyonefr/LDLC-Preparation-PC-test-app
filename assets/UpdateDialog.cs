using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public sealed class AllInAppUpdateDialog : Form
{
    private readonly Bitmap brands;
    private readonly Label release;
    private readonly Button update, later, minimize, maximize, close;
    private Font releaseFont, actionFont, captionFont;
    private float scale, offsetX, offsetY;

    [DllImport("user32.dll")] private static extern bool ReleaseCapture();
    [DllImport("user32.dll")] private static extern IntPtr SendMessage(IntPtr hwnd, int message, IntPtr wparam, IntPtr lparam);

    public AllInAppUpdateDialog(string edition, string version, byte[] brandBytes)
    {
        using (var stream = new MemoryStream(brandBytes))
        using (var image = Image.FromStream(stream))
            brands = new Bitmap(image);

        Name = "AllInAppUpdateDialog";
        Text = "Mise \u00e0 jour All in App";
        AccessibleName = Text;
        AutoScaleMode = AutoScaleMode.None;
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.CenterScreen;
        BackColor = Color.FromArgb(4, 15, 44);
        ForeColor = Color.White;
        DoubleBuffered = true;
        var area = Screen.FromPoint(Cursor.Position).WorkingArea;
        MaximizedBounds = area;
        double fit = Math.Min(1, Math.Min((area.Width - 24) / 880.0, (area.Height - 24) / 440.0));
        ClientSize = new Size((int)(880 * fit), (int)(440 * fit));

        release = new Label { Name = "AvailableVersion", BackColor = Color.Transparent, ForeColor = Color.White,
            Text = edition + " : version " + version + " disponible.", TextAlign = ContentAlignment.MiddleCenter };
        update = CreateButton("UpdateNow", "Mettre \u00e0 jour maintenant", true);
        later = CreateButton("UpdateLater", "Plus tard", false);
        update.DialogResult = DialogResult.OK;
        later.DialogResult = DialogResult.Cancel;
        AcceptButton = update;
        CancelButton = later;
        minimize = CreateCaption("MinimizeWindow", "\u2212", "R\u00e9duire", delegate { WindowState = FormWindowState.Minimized; });
        maximize = CreateCaption("MaximizeWindow", "\u25a1", "Agrandir ou restaurer", delegate
        {
            WindowState = WindowState == FormWindowState.Maximized ? FormWindowState.Normal : FormWindowState.Maximized;
        });
        close = CreateCaption("CloseWindow", "\u00d7", "Fermer", delegate { DialogResult = DialogResult.Cancel; });
        Controls.AddRange(new Control[] { release, update, later, minimize, maximize, close });
        Resize += delegate { if (WindowState != FormWindowState.Minimized) Arrange(); };
        Arrange();
        Shown += delegate { update.Focus(); };
    }

    private static Button CreateButton(string name, string text, bool main)
    {
        return new UpdateButton(main) { Name = name, Text = text, AccessibleName = text };
    }

    private static Button CreateCaption(string name, string glyph, string description, EventHandler action)
    {
        var control = new Button { Name = name, Text = glyph, AccessibleName = description, TabStop = false,
            FlatStyle = FlatStyle.Flat, UseVisualStyleBackColor = false, BackColor = Color.FromArgb(8, 24, 53), ForeColor = Color.White };
        control.FlatAppearance.BorderSize = 0;
        control.FlatAppearance.MouseOverBackColor = Color.FromArgb(25, 59, 104);
        control.Click += action;
        return control;
    }

    private Rectangle BoundsAt(float x, float y, float width, float height)
    {
        return Rectangle.Round(new RectangleF(offsetX + x * scale, offsetY + y * scale, width * scale, height * scale));
    }

    private void Arrange()
    {
        scale = Math.Min(ClientSize.Width / 880f, ClientSize.Height / 440f);
        if (scale <= 0) return;
        offsetX = (ClientSize.Width - 880 * scale) / 2;
        offsetY = (ClientSize.Height - 440 * scale) / 2;
        release.Bounds = BoundsAt(38, 236, 804, 52);
        update.Bounds = BoundsAt(112, 312, 406, 62);
        later.Bounds = BoundsAt(538, 312, 230, 62);
        minimize.Bounds = BoundsAt(691, 8, 54, 35);
        maximize.Bounds = BoundsAt(754, 8, 54, 35);
        close.Bounds = BoundsAt(816, 8, 54, 35);
        var oldRelease = releaseFont; var oldAction = actionFont; var oldCaption = captionFont;
        release.Font = releaseFont = new Font("Segoe UI", 30 * scale, FontStyle.Bold, GraphicsUnit.Pixel);
        update.Font = later.Font = actionFont = new Font("Segoe UI", 25 * scale, FontStyle.Bold, GraphicsUnit.Pixel);
        minimize.Font = maximize.Font = close.Font = captionFont = new Font("Segoe UI", 27 * scale, FontStyle.Regular, GraphicsUnit.Pixel);
        if (oldRelease != null) oldRelease.Dispose();
        if (oldAction != null) oldAction.Dispose();
        if (oldCaption != null) oldCaption.Dispose();
        var previousRegion = Region;
        using (var border = Rounded(new RectangleF(0, 0, ClientSize.Width, ClientSize.Height), 14 * scale))
            Region = WindowState == FormWindowState.Maximized ? null : new Region(border);
        if (previousRegion != null) previousRegion.Dispose();
        Invalidate();
    }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        if (e.Button == MouseButtons.Left && BoundsAt(0, 0, 690, 52).Contains(e.Location) && WindowState == FormWindowState.Normal)
        {
            ReleaseCapture();
            SendMessage(Handle, 0xA1, (IntPtr)2, IntPtr.Zero);
        }
    }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        var g = e.Graphics;
        var state = g.Save();
        g.Clear(BackColor);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TranslateTransform(offsetX, offsetY);
        g.ScaleTransform(scale, scale);
        var canvas = new Rectangle(0, 0, 880, 440);
        using (var background = new LinearGradientBrush(canvas, Color.FromArgb(5, 27, 55), Color.FromArgb(9, 12, 49), 64f))
            g.FillRectangle(background, canvas);
        Glow(g, new Rectangle(-170, -146, 570, 360), Color.FromArgb(175, 0, 123, 194));
        Glow(g, new Rectangle(570, 220, 520, 400), Color.FromArgb(185, 85, 34, 178));
        Sweep(g, new PointF(-26, 166), new PointF(35, 83), new PointF(114, 55), new PointF(196, 41), Color.FromArgb(0, 231, 255), Color.Transparent);
        Sweep(g, new PointF(615, 449), new PointF(704, 430), new PointF(813, 401), new PointF(887, 346), Color.FromArgb(102, 53, 242), Color.FromArgb(255, 202, 48));
        using (var header = new SolidBrush(Color.FromArgb(8, 24, 53))) g.FillRectangle(header, 0, 0, 880, 52);
        using (var line = new Pen(Color.FromArgb(50, 106, 177), 1.3f))
        {
            g.DrawLine(line, 0, 52, 880, 52);
            g.DrawLine(line, 82, 15, 82, 38);
            using (var outer = Rounded(new RectangleF(1, 1, 878, 438), 14)) g.DrawPath(line, outer);
        }
        using (var cyan = new SolidBrush(Color.FromArgb(0, 196, 247)))
            g.FillPolygon(cyan, new[] { new Point(29,34), new Point(39,16), new Point(54,16), new Point(44,34) });
        using (var yellow = new SolidBrush(Color.FromArgb(255, 197, 34)))
            g.FillPolygon(yellow, new[] { new Point(40,39), new Point(50,21), new Point(64,21), new Point(54,39) });
        using (var title = new Font("Segoe UI Semibold", 21, GraphicsUnit.Pixel))
            g.DrawString(Text, title, Brushes.White, 101, 12);
        g.DrawImage(brands, new Rectangle(218, 66, 465, 65));
        using (var divider = new Pen(Color.FromArgb(174, 193, 231), 2)) g.DrawLine(divider, 417, 76, 417, 124);
        DrawDownload(g);
        g.Restore(state);
    }

    private static void DrawDownload(Graphics g)
    {
        var icon = new Rectangle(397, 145, 86, 84);
        using (var gradient = new LinearGradientBrush(icon, Color.FromArgb(0, 237, 247), Color.FromArgb(119, 68, 244), 60f))
        using (var stroke = new Pen(gradient, 6) { StartCap = LineCap.Round, EndCap = LineCap.Round, LineJoin = LineJoin.Round })
        {
            g.DrawArc(stroke, icon, 181, 149);
            g.DrawArc(stroke, icon, 0, 149);
            g.DrawLines(stroke, new[] { new Point(468,165), new Point(480,169), new Point(479,155) });
            g.DrawLines(stroke, new[] { new Point(413,209), new Point(401,205), new Point(402,219) });
        }
        using (var blue = new Pen(Color.FromArgb(0, 226, 251), 5) { StartCap=LineCap.Round, EndCap=LineCap.Round, LineJoin=LineJoin.Round })
        {
            g.DrawLine(blue, 440, 165, 440, 193);
            g.DrawLines(blue, new[] { new Point(431,184), new Point(440,193), new Point(449,184) });
        }
        using (var yellow = new Pen(Color.FromArgb(255, 198, 29), 5) { StartCap=LineCap.Round, EndCap=LineCap.Round })
            g.DrawLine(yellow, 426, 202, 454, 202);
    }

    private static void Sweep(Graphics g, PointF a, PointF b, PointF c, PointF d, Color first, Color last)
    {
        using (var gradient = new LinearGradientBrush(a, d, first, last))
        {
            using (var bloom = new Pen(Color.FromArgb(34, first), 10)) { g.DrawBezier(bloom, a, b, c, d); }
            using (var edge = new Pen(gradient, 1.8f)) g.DrawBezier(edge, a, b, c, d);
        }
    }

    private static void Glow(Graphics g, Rectangle bounds, Color center)
    {
        using (var ellipse = new GraphicsPath())
        {
            ellipse.AddEllipse(bounds);
            using (var brush = new PathGradientBrush(ellipse))
            {
                brush.CenterColor = center;
                brush.SurroundColors = new[] { Color.FromArgb(0, center) };
                g.FillPath(brush, ellipse);
            }
        }
    }

    private static GraphicsPath Rounded(RectangleF r, float radius)
    {
        float d = radius * 2;
        var path = new GraphicsPath();
        path.AddArc(r.Left, r.Top, d, d, 180, 90);
        path.AddArc(r.Right - d, r.Top, d, d, 270, 90);
        path.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        path.AddArc(r.Left, r.Bottom - d, d, d, 90, 90);
        path.CloseFigure();
        return path;
    }

    protected override void Dispose(bool disposing)
    {
        base.Dispose(disposing);
        if (!disposing) return;
        brands.Dispose();
        if (releaseFont != null) releaseFont.Dispose();
        if (actionFont != null) actionFont.Dispose();
        if (captionFont != null) captionFont.Dispose();
    }

    private sealed class UpdateButton : Button
    {
        private readonly bool primary;
        public UpdateButton(bool primary)
        {
            this.primary = primary;
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer, true);
            Cursor = Cursors.Hand;
            FlatStyle = FlatStyle.Flat;
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            var bounds = new Rectangle(1, 1, Width - 3, Height - 3);
            bool hover = ClientRectangle.Contains(PointToClient(Cursor.Position));
            using (var shape = Rounded(bounds, Math.Max(4, Height * 0.18f)))
            using (var fill = new LinearGradientBrush(bounds,
                primary ? Color.FromArgb(hover ? 39 : 0, 176, 244) : Color.FromArgb(hover ? 20 : 6, 25, 57),
                primary ? Color.FromArgb(1, 47, 183) : Color.FromArgb(10, 15, 50), 90f))
            using (var border = new Pen(primary ? Color.FromArgb(12, 207, 255) : Color.FromArgb(151, 185, 255), Math.Max(1f, Height / 31f)))
            {
                g.FillPath(fill, shape);
                g.DrawPath(border, shape);
            }
            TextRenderer.DrawText(g, Text, Font, ClientRectangle, Color.White,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
            if (Focused && ShowFocusCues) ControlPaint.DrawFocusRectangle(g, Rectangle.Inflate(bounds, -6, -6), Color.White, Color.Navy);
        }
        protected override void OnMouseEnter(EventArgs e) { base.OnMouseEnter(e); Invalidate(); }
        protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); Invalidate(); }
    }
}
