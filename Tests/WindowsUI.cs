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
    static T Field<T>(object instance,string name){
        return (T)instance.GetType().GetField(name,BindingFlags.Instance|BindingFlags.NonPublic).GetValue(instance);
    }
    static void InitHandles(Control parent){
        var handle=parent.Handle;
        foreach(Control child in parent.Controls)InitHandles(child);
    }
    static void LoadOffscreen(Form f){
        f.StartPosition=FormStartPosition.Manual;
        f.ShowInTaskbar=false;
        f.Location=new Point(-16000,-16000);
        f.Show();
        Application.DoEvents();
    }
    static void Shot(Form f,string name){
        using(var b=new Bitmap(f.ClientSize.Width,f.ClientSize.Height)){
            f.FormBorderStyle=FormBorderStyle.None;
            f.ClientSize=b.Size;
            var h=f.Handle;
            InitHandles(f);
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
            var structured=lib.Add(Path.GetFullPath("build/fixtures/Chapters.pdf"));
            using(var editor=new ConvertDialog(lib,structured)){
                LoadOffscreen(editor);
                for(int i=0;i<500&&Field<Reflow.Preview>(editor,"source")==null;i++){Application.DoEvents();Thread.Sleep(10);}
                var auto=Field<CheckBox>(editor,"numbers");auto.Checked=true;
                var box=Field<TextBox>(editor,"body");
                if(!box.Text.Contains("4.1 Острова"))throw new Exception("Converter editor stale");
                Shot(editor,"structure");
                Invoke(editor,"Export",false);
            }
            if(!new Library(dir).Settings.Conversion.Number)throw new Exception("Conversion settings not saved");
            var converted=lib.List().First(b=>b.name.EndsWith(".epub"));
            using(var reader=new Reading(lib,converted)){
                LoadOffscreen(reader);
                for(int i=0;i<200&&!Field<bool>(reader,"ready");i++){Application.DoEvents();Thread.Sleep(10);}
                Shot(reader,"chapter-read");
                var flow=Field<FlowLayout>(reader,"layout");
                if(flow==null||flow.Targets.Count<1)throw new Exception("No note targets");
                var panel=Field<PaperPanel>(reader,"page");
                var rect=flow.Targets.First().Box;
                var point=Point.Round(new PointF(rect.Left+rect.Width/2,rect.Top+rect.Height/2));
                typeof(Control).GetMethod("OnMouseClick",BindingFlags.Instance|BindingFlags.NonPublic).Invoke(panel,new object[]{new MouseEventArgs(MouseButtons.Left,1,point.X,point.Y,0)});
                var note=Field<Panel>(reader,"footnote");
                if(note==null||!note.Controls.OfType<Panel>().Single().Controls.OfType<Label>().Single().Text.Contains("Старинный"))throw new Exception("Wrong note");
                Shot(reader,"footnote");
                if(!note.Visible || !note.IsHandleCreated || note.Parent!=panel)throw new Exception("Panel not visible");
                Invoke(reader,"Turn",1);
                if(Field<Panel>(reader,"footnote")!=null)throw new Exception("Note should be dismissed");
                Shot(reader,"second-chapter");
                if(!flow.Targets.Any(t=>t.Note.Contains("меди")))throw new Exception("New chapter did not select its own note");
                Invoke(reader,"ScaleBy",4);
                Shot(reader,"larger");
            }
            using(var home=new Shelf(lib)){
                home.GetType().GetField("books",BindingFlags.Instance|BindingFlags.NonPublic).SetValue(home,lib.List());
                Invoke(home,"SwitchTheme");Invoke(home,"ShowShelf");Shot(home,"night");
                if(new Library(dir).Settings.People[0].Theme!=2||lib.Settings.People[1].Theme!=0)throw new Exception("Theme not isolated");
            }
            using(var reader=new Reading(lib,converted)){
                LoadOffscreen(reader);
                for(int i=0;i<200&&!Field<bool>(reader,"ready");i++){Application.DoEvents();Thread.Sleep(10);}
                Invoke(reader,"Turn",0);
                Shot(reader,"night-read");
                Invoke(reader,"ShowFootnote","1. Старинный угломерный прибор.");Shot(reader,"night-note");
            }
            Console.WriteLine("OK click on note, dismissal, theme persistence and converter settings.");
            Console.WriteLine("OK Windows UI, reader switching, turn, bookmark, saved position and independent second reader, PDF preview.");
        }finally{if(Directory.Exists(dir))Directory.Delete(dir,true);}
    }
}
