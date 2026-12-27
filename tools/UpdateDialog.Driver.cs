// Compiled only by the native tests, in the same assembly as the test copy of the form.
internal static class DialogDriver
{
    static void Capture(AllInAppUpdateDialog ui,string name,string folder) {
        using(var picture=new Bitmap(ui.Width,ui.Height)) {
            ui.DrawToBitmap(picture,new Rectangle(0,0,ui.Width,ui.Height));
            picture.Save(Path.Combine(folder,name+".png"),System.Drawing.Imaging.ImageFormat.Png);
        }
    }
    public static void Attach(AllInAppUpdateDialog ui) {
        var timer=new System.Windows.Forms.Timer {Interval=60};
        string folder=Environment.GetEnvironmentVariable("DIALOG_TEST");
        string test=Path.GetFileName(folder);
        bool clicked=false,bar=false;
        var watch=new Stopwatch();
        timer.Tick+=delegate {
            try {
                Button now=(Button)ui.Controls["UpdateNow"], later=(Button)ui.Controls["UpdateLater"], launch=(Button)ui.Controls["Launch"];
                string log=Path.Combine(folder,"events.txt");
                if(now.Visible && now.Text=="Réessayer") {
                    File.AppendAllText(log,"error "+ui.Status+"\r\n");
                    Capture(ui,"error",folder);
                    timer.Stop(); later.PerformClick(); return;
                }
                if(now.Visible && !clicked) {
                    if(!ui.ClientRectangle.Contains(now.Bounds) || !ui.ClientRectangle.Contains(later.Bounds)) throw new Exception("Buttons outside form");
                    if(!ui.Status.EndsWith(" disponible.")) throw new Exception("No availability text");
                    Capture(ui,"offer",folder);
                    if(test=="now") {
                        var saved=ui.Size;
                        foreach(int dpi in new[]{96,120,144,168,192}) {
                            ui.ClientSize=AllInAppUpdateDialog.Fit(dpi,new Size(2560,1440));
                            if(!ui.ClientRectangle.Contains(now.Bounds) || now.Bounds.IntersectsWith(later.Bounds)) throw new Exception("DPI overlap");
                            Capture(ui,"offer-"+dpi,folder);
                        }
                        ui.Size=saved;
                    }
                    clicked=true;
                    if(test=="later") { timer.Stop(); File.AppendAllText(log,"later"); later.PerformClick(); return; }
                    watch.Start(); File.AppendAllText(log,"now "+ui.Status+"\r\n"); now.PerformClick(); return;
                }
                if(!bar && ui.Percent>28 && ui.Percent<100) { Capture(ui,"progress",folder); bar=true; }
                if(ui.Percent>=100 && ui.Elapsed<5000) throw new Exception("Early completion");
                if(launch.Visible && launch.Enabled) {
                    if(File.Exists(Path.Combine(folder,"started.txt"))) throw new Exception("Unrequested launch");
                    if(ui.Percent!=100 || ui.Elapsed<5000 || (test=="slow" && watch.ElapsedMilliseconds<6000)) throw new Exception("Invalid completion");
                    if(!bar || !ui.Status.EndsWith(" installée.")) throw new Exception("Completion missing");
                    Capture(ui,"complete",folder);
                    File.AppendAllText(log,"launch "+ui.Elapsed+" ms "+ui.Status+"\r\n"); if(test!="rollback") timer.Stop(); launch.PerformClick();
                }
            } catch(Exception ex) {
                File.WriteAllText(Path.Combine(folder,"failure.txt"),ex.ToString()); Environment.Exit(19);
            }
        };
        timer.Start();
    }
}
