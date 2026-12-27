using System;
using System.IO;
using System.Drawing;
using System.Windows.Forms;
using System.Net;
using System.Diagnostics;
using System.Security.Cryptography;
using System.Reflection;
[assembly:AssemblyVersion("VERSION")]
[assembly:AssemblyFileVersion("VERSION")]
[assembly:AssemblyProduct("All in App TEST uniquement")]
class Demo {
    const string Current="VERSION", Old="AllInApp-TEST-2.7.9.exe", Next="AllInApp-TEST-2.7.10.exe";
    static string folder=AppDomain.CurrentDomain.BaseDirectory;
    static string destination=Path.Combine(folder,Next);
    static byte[] Resource(string name){
        using(var s=Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
        using(var m=new MemoryStream()){s.CopyTo(m);return m.ToArray();}
    }
    static string Hash(string path){
        using(var h=SHA256.Create()) using(var f=File.OpenRead(path))
            return BitConverter.ToString(h.ComputeHash(f)).Replace("-","");
    }
    static void Check(string path){
        if(Hash(path)!="EXPECTED_HASH" || FileVersionInfo.GetVersionInfo(path).FileVersion!="2.7.10.0")
            throw new Exception("Le fichier reçu ne correspond pas au programme de test.");
    }
    static void Home(){
        using(var f=new Form())
        using(var s=new MemoryStream(Resource("home")))
        using(var img=Image.FromStream(s)){
            f.Text="All in App TEST "+Current;
            f.StartPosition=FormStartPosition.CenterScreen;
            f.ClientSize=new Size(780,360);
            f.FormBorderStyle=FormBorderStyle.FixedSingle;
            f.MaximizeBox=false;
            f.BackgroundImage=img; f.BackgroundImageLayout=ImageLayout.Stretch;
            f.ForeColor=Color.White;
            f.Font=new Font("Segoe UI",12,FontStyle.Bold);
            f.Controls.Add(new Label {Left=24,Top=80,Width=205,Height=220,BackColor=Color.Transparent,
                Text="MODE TEST\n\nVersion "+Current+"\n\nAucun module\nAucune installation"});
            f.Controls.Add(new Label {Left=271,Top=243,Width=475,Height=42,BackColor=Color.Transparent,Text="All in App de test lancé • "+Current});
            var quit=new Button{Text="Quitter",Left=558,Top=287,Width=160,Height=38,BackColor=Color.RoyalBlue,FlatStyle=FlatStyle.Flat};
            quit.Click+=delegate { f.Close(); };
            f.Controls.Add(quit); f.CancelButton=quit;
            Application.Run(f);
        }
    }
#if STARTER
    static bool Offer(){
        var ui=AllInAppUpdateDialog.Open("LDLC TEST",Current,"2.7.10.0",Resource("art"));
        try{
            while(true){
                if(ui.WaitChoice()!="install") return true;
                string tmp=destination+"."+Guid.NewGuid().ToString("N")+".part";
                bool created=false;
                try{
                    if(File.Exists(destination))throw new Exception("La 2.7.10 existe déjà. Utilisez un dossier vide pour ce test.");
                    ui.Report("Téléchargement de la mise à jour…",3);
                    ServicePointManager.SecurityProtocol=SecurityProtocolType.Tls12;
                    var req=(HttpWebRequest)WebRequest.Create("https://github.com/holyonefr/LDLC-Preparation-PC-test-app/releases/download/demo-premier-affichage-279/"+Next);
                    req.UserAgent="AllInApp-Test";req.Timeout=15000;req.ReadWriteTimeout=15000;
                    using(var response=req.GetResponse())
                    using(var input=response.GetResponseStream())
                    using(var output=new FileStream(tmp,FileMode.CreateNew,FileAccess.Write)){
                        byte[] bytes=new byte[65536];int n;
                        while((n=input.Read(bytes,0,bytes.Length))>0){
                            output.Write(bytes,0,n);
                            if(output.Length>8000000) throw new IOException();
                            if(response.ContentLength>0)ui.Report("",3+(int)(65*output.Length/response.ContentLength));
                        }
                        output.Flush(true);
                    }
                    ui.Report("Installation de la mise à jour…",75);Check(tmp);
                    ui.Report("Renommage du fichier .exe…",85);
                    File.Move(tmp,destination);created=true;
                    ui.Report("Vérification de la nouvelle version…",94);Check(destination);
                    ui.Complete();
                    if(ui.WaitChoice()=="launch"){
                        using(var guard=File.Open(destination,FileMode.Open,FileAccess.Read,FileShare.Read)){
                            Check(destination);
                            Process.Start(new ProcessStartInfo(destination,Process.GetCurrentProcess().Id+" "+Hash(Application.ExecutablePath)+(string.Equals(Application.ExecutablePath,Path.Combine(folder,Old),StringComparison.OrdinalIgnoreCase)?" clean":" keep")){UseShellExecute=false,WorkingDirectory=folder});
                        }
                    }
                    return false;
                }catch(Exception e){
                    if(created && File.Exists(destination) && Hash(destination)=="EXPECTED_HASH") File.Delete(destination);
                    ui.Fail(e is WebException?"Téléchargement impossible. Vérifiez la connexion.":e is IOException || e is UnauthorizedAccessException?"Vérifiez les droits sur le dossier et les fichiers ouverts.":e.Message,true);
                }finally{if(File.Exists(tmp))File.Delete(tmp);}
            }
        }finally{ui.Shutdown();}
    }
#endif
    [STAThread] static void Main(string[] args){
        Application.EnableVisualStyles();
        try{
#if STARTER
            if(!Offer())return;
#else
            int id;
            if(args.Length==3 && args[2]=="clean" && int.TryParse(args[0],out id)){
                try{using(var parent=Process.GetProcessById(id))parent.WaitForExit(10000);}catch(ArgumentException){}
                string old=Path.Combine(folder,Old);
                if(File.Exists(old) && Hash(old)==args[1] && FileVersionInfo.GetVersionInfo(old).ProductName=="All in App TEST uniquement" && FileVersionInfo.GetVersionInfo(old).FileVersion=="2.7.9.0")File.Delete(old);
            }
#endif
            Home();
        }catch(Exception e){MessageBox.Show(e.Message,"All in App TEST");}
    }
}
