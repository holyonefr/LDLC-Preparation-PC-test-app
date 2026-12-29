using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

// The helper owns one STA message loop throughout download, replacement and launch.
public sealed class AllInAppUpdateDialog : Form
{
    [DllImport("user32.dll")] static extern bool ReleaseCapture();
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h,int m,IntPtr w,IntPtr l);
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    readonly AutoResetEvent input = new AutoResetEvent(false);
    readonly Stopwatch clock = new Stopwatch();
    readonly System.Windows.Forms.Timer frame = new System.Windows.Forms.Timer { Interval=15 };
    readonly Bitmap artwork;
    readonly string target, original;
    readonly Button update, later, launch, minimize, maximize, close;
    string status, installed, choice;
    bool running, verified, closing, failed;
    double percentage, limit;
    long fullAt;
    float scale, dx, dy;
    public string Status { get { return status; } }
    public double Percent { get { return percentage; } }
    public long Elapsed { get { return clock.ElapsedMilliseconds; } }

    public static AllInAppUpdateDialog Open(string edition,string current,string version,byte[] image)
    {
        AllInAppUpdateDialog ui=null;
        Exception error=null;
        using(var ready=new ManualResetEvent(false)) {
            var thread=new Thread(delegate() {
                try {
                    try { SetThreadDpiAwarenessContext(new IntPtr(-4)); } catch(EntryPointNotFoundException) {}
                    ui=new AllInAppUpdateDialog(edition,current,version,image);
                    ui.Shown+=delegate { ready.Set(); };
                    Application.Run(ui);
                } catch(Exception ex) {
                    error=ex;
                    try { ready.Set(); } catch(ObjectDisposedException) {}
                } finally { if(ui!=null) ui.input.Set(); }
            });
            thread.IsBackground=true;
            thread.SetApartmentState(ApartmentState.STA);
            thread.Start();
            ready.WaitOne();
            if(error!=null) throw error;
            return ui;
        }
    }
    public void BeginMigration() { Invoke((Action)delegate { Choose("install"); }); }
    public string WaitChoice() { input.WaitOne(); return choice; }
    public void Shutdown() { if(!IsDisposed) Invoke((Action)delegate { closing=true; Close(); }); }
    public void Report(string message,int value) {
        Invoke((Action)delegate {
            if(message!=null && message.Length>0) status=message;
            limit=Math.Max(limit,Math.Min(99,value));
            Invalidate();
        });
    }
    public void Complete() { Invoke((Action)delegate { verified=true; limit=99; }); }
    public void Fail(string message,bool canReturn) {
        Invoke((Action)delegate {
            running=verified=false;
            clock.Stop(); frame.Stop(); percentage=0;
            installed=canReturn ? original : target;
            failed=true; status=message;
            update.Text="Réessayer"; later.Text=canReturn ? "Version actuelle" : "Fermer";
            update.Visible=later.Visible=true; launch.Visible=false;
            update.Visible=canReturn;
            if(!canReturn) later.Bounds=Box(368.5f,355.5f,263,69);
            close.Enabled=update.Enabled=later.Enabled=true;
            AcceptButton=canReturn?update:later; (canReturn?update:later).Focus(); Invalidate();
        });
    }
    void Choose(string action) {
        if(running || closing || !close.Enabled) return;
        choice=action;
        if(action=="install") {
            running=true; failed=verified=false;
            status="Mise à jour vers la version "+target+"…";
            update.Visible=later.Visible=false; close.Enabled=false;
            percentage=0; limit=2; fullAt=-1;
            clock.Restart(); frame.Start(); Refresh();
        } else {
            launch.Enabled=update.Enabled=later.Enabled=close.Enabled=false;
        }
        input.Set();
    }
    void Tick() {
        long ms=Elapsed;
        if(fullAt>=0) {
            if(ms-fullAt<180) return;
            running=false; frame.Stop(); clock.Stop();
            installed=target; status="Version "+target+" installée.";
            launch.Visible=launch.Enabled=close.Enabled=update.Enabled=later.Enabled=true;
            AcceptButton=launch; launch.Focus();
        } else {
            double goal=Math.Min(limit,ms/50.0);
            percentage+=Math.Min(goal-percentage,Math.Max(0.35,(goal-percentage)*0.22));
            if(verified && ms>=5000 && percentage>=98.95) { percentage=100; fullAt=ms; }
        }
        Invalidate();
    }
    public static Size Fit(float dpi,Size area) {
        double s=Math.Min(0.60*dpi/96.0,Math.Min(area.Width*0.60/1000.0,area.Height*0.60/500.0));
        int h=Math.Max(1,(int)Math.Floor(500*s+0.000001));
        return new Size(h*2,h);
    }
    public static string DisplayVersion(string value) {
        Version parsed;
        return Version.TryParse(value, out parsed) && parsed.Revision == 0 ? parsed.ToString(3) : value;
    }

    AllInAppUpdateDialog(string edition,string current,string version,byte[] image) {
        using(var stream=new MemoryStream(image))
        using(var source=Image.FromStream(stream)) artwork=new Bitmap(source);
        Name="AllInAppUpdateDialog"; Text="Mise à jour All in App";
        original=installed=DisplayVersion(current); target=DisplayVersion(version);
        status=(edition=="NUMERIKS" ? "Numerik's" : edition)+" : version "+target+" disponible.";
        FormBorderStyle=FormBorderStyle.None; AutoScaleMode=AutoScaleMode.None;
        BackColor=Color.FromArgb(4,20,45); DoubleBuffered=true;
        StartPosition=FormStartPosition.Manual;
        var area=Screen.FromPoint(Cursor.Position).WorkingArea;
        MaximizedBounds=area;
        Location=area.Location;
        using(var g=CreateGraphics()) ClientSize=Fit(g.DpiX,area.Size);
        Location=new Point(area.Left+(area.Width-Width)/2,area.Top+(area.Height-Height)/2);
        update=Make("UpdateNow","Mettre à jour maintenant",delegate { Choose("install"); });
        later=Make("UpdateLater","Plus tard",delegate { Choose("later"); });
        launch=Make("Launch","Lancer le All in App",delegate { Choose("launch"); });
        launch.Visible=false;
        minimize=Make("MinimizeWindow","Réduire",delegate { WindowState=FormWindowState.Minimized; });
        maximize=Make("MaximizeWindow","Agrandir",delegate {
            MaximizedBounds=Screen.FromControl(this).WorkingArea;
            WindowState=WindowState==FormWindowState.Maximized ? FormWindowState.Normal : FormWindowState.Maximized;
        });
        close=Make("CloseWindow","Fermer",delegate { Choose("close"); });
        AcceptButton=update;
        FormClosing+=delegate(object sender,FormClosingEventArgs e) {
            if(!closing && e.CloseReason==CloseReason.UserClosing) { e.Cancel=true; if(close.Enabled) Choose("close"); }
        };
        Shown+=delegate { Arrange(); Refresh(); };
        Resize+=delegate { Arrange(); };
        frame.Tick+=delegate { Tick(); };
        Arrange();
    }
    protected override void WndProc(ref Message m) {
        base.WndProc(ref m);
        if(m.Msg==0x02E0 && update!=null && WindowState==FormWindowState.Normal)
            ClientSize=Fit(m.WParam.ToInt32() & 65535,Screen.FromControl(this).WorkingArea.Size);
    }
    protected override void Dispose(bool disposing) {
        if(disposing) { frame.Dispose(); if(artwork!=null) artwork.Dispose(); }
        base.Dispose(disposing);
    }
    sealed class SurfaceButton : Button {
        public Action<Graphics,bool> Render;
        bool hovered;
        public SurfaceButton() {
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
            UseVisualStyleBackColor=false;
            BackColor=Rgb(0x071633);
        }
        protected override void OnMouseEnter(EventArgs e) { base.OnMouseEnter(e); hovered=true; Invalidate(); }
        protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); hovered=false; Invalidate(); }
        protected override void OnEnabledChanged(EventArgs e) { hovered=false; base.OnEnabledChanged(e); Invalidate(); }
        // A themed Button can skip OnPaintBackground on its first WM_PAINT.
        // Paint a complete opaque frame, even when the previous buffer is black.
        protected override void OnPaintBackground(PaintEventArgs e) {}
        protected override void OnPaint(PaintEventArgs e) {
            var owner=Parent as AllInAppUpdateDialog;
            if(Width<1 || Height<1) return;
            using(var pixels=new Bitmap(Width,Height))
            using(var g=Graphics.FromImage(pixels)) {
                g.Clear(BackColor);
                if(owner!=null && owner.scale>0 && Render!=null) {
                    var saved=g.Save();
                    g.TranslateTransform(-Left,-Top);
                    owner.OnPaintBackground(new PaintEventArgs(g,Bounds));
                    g.Restore(saved);
                    Render(g,Enabled && ((hovered && ClientRectangle.Contains(PointToClient(Cursor.Position))) || (TabStop && Focused && ShowFocusCues)));
                }
                e.Graphics.DrawImageUnscaled(pixels,0,0);
            }
        }
    }
    Button Make(string name,string title,EventHandler click) {
        var b=new SurfaceButton {Name=name,Text=title,ForeColor=Color.White};
        b.Click+=click;
        b.TabStop=!name.EndsWith("Window");
        b.Render=delegate(Graphics g,bool hot) {
            g.SmoothingMode=SmoothingMode.AntiAlias;
            g.TextRenderingHint=System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
            g.ScaleTransform(scale,scale);
            float w=b.Width/scale,h=b.Height/scale;
            if(name.EndsWith("Window")) {
                if(hot) using(var hover=new SolidBrush(b==close ? Rgb(0xc63249) : Rgb(0x183961)))
                using(var shape=Round(new RectangleF(2,2,w-4,h-4),7)) g.FillPath(hover,shape);
                g.TranslateTransform(w/2,h/2);
                using(var p=new Pen(Color.White,2.7f)) {
                    if(name=="MinimizeWindow") g.DrawLine(p,-9,0,9,0);
                    else if(name=="MaximizeWindow" && WindowState==FormWindowState.Maximized) {
                        g.DrawRectangle(p,-9,-5,14,14);
                        g.DrawLines(p,new[]{new Point(-5,-8),new Point(-5,-9),new Point(9,-9),new Point(9,5),new Point(8,5)});
                    }
                    else if(name=="MaximizeWindow") g.DrawRectangle(p,-8,-8,16,16);
                    else { g.DrawLine(p,-8,-8,8,8); g.DrawLine(p,8,-8,-8,8); }
                }
                return;
            }
            var rect=new RectangleF(1,1,w-2,h-2);
            using(var path=Round(rect,13))
            using(var fill=Gradient(rect,b==launch?75f:60f,b==launch?0x02b9ed:0x00a9ef,0x0861e1,0x0437a5))
            using(var dark=new SolidBrush(Color.FromArgb(202,8,22,43)))
            using(var pen=new Pen(hot?Color.White:Rgb(b==later?0x9bb9ed:0x21d8f8),2)) {
                g.FillPath(b==later?(Brush)dark:fill,path); g.DrawPath(pen,path);
            }
            Write(g,b.Text,rect,b==launch?26.5f:29,Color.White,true);
        };
        Controls.Add(b); return b;
    }
    Rectangle Box(float x,float y,float w,float h) {
        return Rectangle.Round(new RectangleF(dx+x*scale,dy+y*scale,w*scale,h*scale));
    }
    void Arrange() {
        if(WindowState==FormWindowState.Minimized || ClientSize.Width<1 || ClientSize.Height<1) return;
        scale=Math.Min(ClientSize.Width/1000f,ClientSize.Height/500f);
        dx=(ClientSize.Width-1000*scale)/2; dy=(ClientSize.Height-500*scale)/2;
        update.Bounds=Box(128,355.5f,460,69); later.Bounds=Box(failed && later.Text=="Fermer" ? 368.5f : 611,355.5f,263,69);
        launch.Bounds=Box(342,355.2f,316,70);
        minimize.Bounds=Box(806-dx/scale,-dy/scale+5,50,50);
        maximize.Bounds=Box(870-dx/scale,-dy/scale+5,50,50); close.Bounds=Box(934-dx/scale,-dy/scale+5,50,50);
        using(var path=Round(ClientRectangle,17.5f*scale)) Region=WindowState==FormWindowState.Maximized?null:new Region(path);
        Invalidate(true);
    }
    protected override void OnMouseDown(MouseEventArgs e) {
        if(e.Button==MouseButtons.Left && e.Y<60*scale && WindowState==FormWindowState.Normal) {
            ReleaseCapture(); SendMessage(Handle,0xA1,(IntPtr)2,IntPtr.Zero);
        }
        base.OnMouseDown(e);
    }
    static Color Rgb(int rgb) { return Color.FromArgb(unchecked((int)0xff000000)|rgb); }
    static GraphicsPath Round(RectangleF r,float radius) {
        var p=new GraphicsPath(); float d=radius*2;
        p.AddArc(r.Left,r.Top,d,d,180,90); p.AddArc(r.Right-d,r.Top,d,d,270,90);
        p.AddArc(r.Right-d,r.Bottom-d,d,d,0,90); p.AddArc(r.Left,r.Bottom-d,d,d,90,90);
        p.CloseFigure(); return p;
    }
    static LinearGradientBrush Gradient(RectangleF r,float angle,int a,int b,int c) {
        var brush=new LinearGradientBrush(r,Rgb(a),Rgb(c),angle);
        brush.InterpolationColors=new ColorBlend { Colors=new[]{Rgb(a),Rgb(b),Rgb(c)},Positions=new[]{0f,.5f,1f} };
        return brush;
    }
    static void Write(Graphics g,string text,RectangleF r,float size,Color color,bool bold) {
        using(var format=new StringFormat {Alignment=StringAlignment.Center,LineAlignment=StringAlignment.Center,FormatFlags=StringFormatFlags.NoWrap})
        using(var brush=new SolidBrush(color)) {
            var style=bold?FontStyle.Bold:FontStyle.Regular;
            using(var font=new Font("Segoe UI",size,style,GraphicsUnit.Pixel))
                size*=Math.Min(1,r.Width/g.MeasureString(text,font,10000,format).Width);
            using(var font=new Font("Segoe UI",size,style,GraphicsUnit.Pixel)) g.DrawString(text,font,brush,r,format);
        }
    }
    static void Glow(Graphics g,RectangleF rect,float radius) {
        using(var path=Round(rect,radius))
        for(int i=14;i>0;i-=2)
            using(var pen=new Pen(Color.FromArgb(4+(14-i)/2,4,185,242),i*2)) g.DrawPath(pen,path);
    }
    void DrawDownload(Graphics g) {
        var saved=g.Save();
        g.TranslateTransform(500,212.25f); g.ScaleTransform(.6615f,.6615f);
        var center=g.Save();
        if(running && fullAt<0) g.RotateTransform((Elapsed%2400)*.15f);
        g.TranslateTransform(-90,-90);
        for(int i=0;i<2;i++) {
            using(var brush=i==0?Gradient(new RectangleF(13,0,152,180),0,0x02e0ef,0x00b8ed,0x5260fa):
                Gradient(new RectangleF(11,10,157,150),14,0x08b5ec,0x4755fa,0x9845ed))
            using(var p=new Pen(brush,10) {StartCap=LineCap.Round,EndCap=LineCap.Round,LineJoin=LineJoin.Round}) {
                g.DrawArc(p,14,14,152,152,183+i*180,151);
                if(i==0) g.DrawLines(p,new[]{new Point(136,50),new Point(159,56),new Point(156,33)});
                else g.DrawLines(p,new[]{new Point(24,147),new Point(21,124),new Point(44,130)});
            }
        }
        g.Restore(center);
        g.TranslateTransform(-90,-90+(running && fullAt<0 ? (float)(-5*Math.Cos(Elapsed*Math.PI*2/1150)):0));
        using(var p=new Pen(Rgb(0x10ccee),8){StartCap=LineCap.Round,EndCap=LineCap.Round,LineJoin=LineJoin.Round}) {
            g.DrawLine(p,90,53,90,98); g.DrawLines(p,new[]{new Point(71,80),new Point(90,99),new Point(109,80)});
            p.Width=9; g.DrawLine(p,64,115,116,115);
        }
        g.Restore(saved);
    }
    protected override void OnPaintBackground(PaintEventArgs e) {
        if(scale<=0) return;
        var g=e.Graphics; var save=g.Save();
        g.SmoothingMode=SmoothingMode.AntiAlias;
        g.TextRenderingHint=System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
        using(var bg=new SolidBrush(BackColor)) g.FillRectangle(bg,ClientRectangle); g.DrawImage(artwork,Box(0,0,1000,500));
        g.TranslateTransform(dx,dy); g.ScaleTransform(scale,scale);
        float top=-dy/scale,left=-dx/scale;
        var header=new RectangleF(left,top,Width/scale,60);
        using(var b=new LinearGradientBrush(header,Rgb(0x0b2244),Rgb(0x071633),10)) g.FillRectangle(b,header);
        using(var p=new Pen(Rgb(0x245598),1.6f)) g.DrawLine(p,left,top+59,1000-left,top+59);
        using(var font=new Font("Segoe UI",25.5f,GraphicsUnit.Pixel)) g.DrawString(Text,font,Brushes.White,28,top+12);
        var tag="Version installée : "+installed;
        var badge=new RectangleF(24,70,Math.Max(210,tag.Length*7.3f+20),30);
        using(var path=Round(badge,6.5f))
        using(var b=new SolidBrush(Color.FromArgb(176,5,25,56)))
        using(var p=new Pen(Rgb(0x5289b4))) { g.FillPath(b,path); g.DrawPath(p,path); }
        Write(g,tag,badge,17f,Rgb(0xd4efff),true);
        DrawDownload(g);
        Write(g,status,new RectangleF(105,274.5f,790,50.5f),failed?23:33.8f,Color.White,true);
        if(!running && launch!=null) {
            var button=launch.Visible?new RectangleF(342,355.2f,316,70):new RectangleF(128,355.5f,460,69);
            if(update.Visible || launch.Visible) Glow(g,button,13);
        }
        if(running) {
            var r=new RectangleF(129.56f,364.35f,740.88f,52.8f);
            Glow(g,r,11.5f);
            using(var path=Round(r,11.5f))
            using(var b=new SolidBrush(Rgb(0x10254c)))
            using(var p=new Pen(Rgb(0x19cfff),1.8f)) {
                g.FillPath(b,path);
                var clip=g.Save(); g.SetClip(path,CombineMode.Intersect);
                var filled=new RectangleF(r.X,r.Y,Math.Max(.1f,r.Width*(float)percentage/100),r.Height);
                using(var f=Gradient(filled,0,0x0046c9,0x008bfa,0x12d8ff)) g.FillRectangle(f,filled);
                g.Restore(clip); g.DrawPath(p,path);
                Write(g,((int)percentage)+" %",r,25,Color.White,true);
            }
        }
        using(var p=new Pen(Rgb(0x34548a),2))
        using(var path=Round(new RectangleF(left+1,top+1,Width/scale-2,Height/scale-2),17.5f)) g.DrawPath(p,path);
        g.Restore(save);
    }
}
