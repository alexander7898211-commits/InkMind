using System;
using System.IO;
using System.Linq;
using System.Drawing;
using System.Windows.Forms;
using System.Reflection;
using System.Collections.Generic;
using System.Text;
using System.Threading;
using InkMind;

class WindowsUI {
    static object Invoke(object obj,string method,params object[] args){
        return obj.GetType().GetMethod(method,BindingFlags.Instance|BindingFlags.NonPublic).Invoke(obj,args);
    }
    static void Shot(Form f,string name){
        using(var b=new Bitmap(f.ClientSize.Width,f.ClientSize.Height)){
            f.FormBorderStyle=FormBorderStyle.None;
            f.ClientSize=b.Size;
            var h=f.Handle;
            foreach(Control c in f.Controls){var handle=c.Handle;}
            f.DrawToBitmap(b,new Rectangle(0,0,b.Width,b.Height));
            b.Save("build/"+name+".png",System.Drawing.Imaging.ImageFormat.Png);
        }
    }
    [STAThread] static void Main(){
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        var dir=Path.Combine(Path.GetTempPath(),Guid.NewGuid().ToString("N"));
        var lib=new Library(dir);
        try{
            Item first=null;
            string[] names={"Смотритель приливов","На берегу","Летние письма","Карта ветров","Петербургские истории","Гравюры"};
            using(var blank=new Shelf(lib)){Shot(blank,"empty");}
            foreach(var name in names){
                string passage=name+"\r\n\r\n"+string.Concat(Enumerable.Repeat("На рассвете море отступило так далеко, что из воды показалась старая мостовая. Между камнями поблёскивали лужицы. В одной из них лежала медная астролябия.\r\n\r\n",60));
                var bytes=Encoding.UTF8.GetBytes(passage);
                var b=lib.Store(name+".txt",bytes.Length,null,new MemoryStream(bytes));
                if(first==null)first=b;
            }
            lib.Settings.People[0].At(first).Favorite=true;
            using(var home=new Shelf(lib)){
                home.GetType().GetField("books",BindingFlags.Instance|BindingFlags.NonPublic).SetValue(home,lib.List());
                Invoke(home,"ShowShelf");Shot(home,"shelf");
                var profile=home.Controls.OfType<ComboBox>().First(c=>c.Left<200);
                if(profile.SelectedIndex!=0)throw new Exception("Missing selection");
                profile.SelectedIndex=1;
                if(lib.Settings.Who!=1)throw new Exception("Profile did not switch.");
                home.Controls.OfType<ComboBox>().First(c=>c.Left<200).SelectedIndex=0;
                lib.Settings.Tiles=false;Invoke(home,"ShowShelf");Shot(home,"list");lib.Settings.Tiles=true;
            }
            using(var reader=new Reading(lib,first)){
                var field=reader.GetType().GetField("ready",BindingFlags.Instance|BindingFlags.NonPublic);
                Invoke(reader,"OpenBook",reader,EventArgs.Empty);
                for(int i=0;i<100&&!((bool)field.GetValue(reader));i++){Application.DoEvents();Thread.Sleep(10);}
                if(!(bool)field.GetValue(reader))throw new Exception("Reader not ready");
                Shot(reader,"read");
                Invoke(reader,"Turn",1);Invoke(reader,"ToggleBookmark");
                var db=new Library(dir);
                if(db.Settings.People[0].At(first).Position<=0||db.Settings.People[0].At(first).Marks.Count!=1||db.Settings.People[1].At(first).Marks.Count!=0)throw new Exception("Bookmark or progress not isolated.");
            }
            using(var dialog=new Prefs(lib)){Shot(dialog,"prefs");}
            using(var server=new HomeServer(lib))using(var dialog=new PairDialog(lib,server)){Shot(dialog,"pair");}
            var approval=new Approval("236981","192.168.10.11");
            using(var dialog=new AccessDialog(lib,approval)){Shot(dialog,"approve");}
            if(approval.Active)throw new Exception("Stale approval");
            var paper=lib.Add(Path.GetFullPath("build/fixtures/Paper.pdf"));
            using(var convert=new ConvertDialog(lib,paper)){
                var field=convert.GetType().GetField("source",BindingFlags.Instance|BindingFlags.NonPublic);
                Invoke(convert,"LoadPreview",convert,EventArgs.Empty);
                for(int i=0;i<500&&field.GetValue(convert)==null;i++){Application.DoEvents();Thread.Sleep(10);}
                if(field.GetValue(convert)==null)throw new Exception("PDF preview failed");
                if(!convert.Controls.OfType<TextBox>().Any(box=>box.Multiline && box.Text.Contains("астролябия")))throw new Exception("No text in preview");
                Shot(convert,"preview");
            }
            Console.WriteLine("OK Windows UI, reader switching, turn, bookmark, saved position and independent second reader, PDF preview.");
        }finally{if(Directory.Exists(dir))Directory.Delete(dir,true);}
    }
}
