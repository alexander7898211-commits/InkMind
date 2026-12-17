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
    static void CheckArrow(Reading reader,Control target,Keys key,int expected){
        target.Focus();
        var msg=Message.Create(target.Handle,0x0100,(IntPtr)(int)key,IntPtr.Zero);
        target.PreProcessMessage(ref msg);
        if(Field<int>(reader,"index")!=expected)throw new Exception("Page after "+target.GetType().Name+" "+key+" should be "+expected);
    }
    static void CheckNoteInk(Reading reader,bool night){
        var page=Field<PaperPanel>(reader,"page");
        using(var b=new Bitmap(page.Width,page.Height)){
            page.DrawToBitmap(b,page.ClientRectangle);
            var box=Field<FlowLayout>(reader,"layout").Targets.First().Box;
            int colorPixels=0;
            // Only inspect the glyph above its underline.
            for(int y=(int)box.Top;y<box.Top+box.Height*0.56;y++)
                for(int x=(int)box.Left+4;x<box.Right-4;x++){
                    Color c=b.GetPixel(x,y);
                    if(c.R>c.G+(night?39:55) && c.R>c.B+30)colorPixels++;
                }
            if(colorPixels<2)throw new Exception("Missing colored reference glyph: "+(night?"night":"day"));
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
                if(!convert.Controls.OfType<RichTextBox>().Any(box=>box.Multiline && box.Text.Contains("астролябия")))throw new Exception("No text in preview");
                Shot(convert,"preview");
            }
            var structured=lib.Add(Path.GetFullPath("build/fixtures/Chapters.pdf"));
            using(var editor=new ConvertDialog(lib,structured)){
                LoadOffscreen(editor);
                for(int i=0;i<500&&Field<Reflow.Preview>(editor,"source")==null;i++){Application.DoEvents();Thread.Sleep(10);}
                var auto=Field<CheckBox>(editor,"numbers");auto.Checked=true;
                var box=Field<RichTextBox>(editor,"body");
                int italic=box.Text.IndexOf("астролябия",StringComparison.Ordinal);
                if(italic<0)throw new Exception("Test word missing in PDF editor");
                box.Select(italic,10);
                if(box.SelectionFont==null||!box.SelectionFont.Italic)throw new Exception("Missing PDF italics in editor");
                box.Select(italic+10,1);
                if(box.SelectionFont.Italic)throw new Exception("Italic leaked onto note");
                box.Select(0,0);box.ScrollToCaret();
                if(!box.Text.Contains("4.1 Острова"))throw new Exception("Converter editor stale");
                Shot(editor,"structure");
                int phrase=box.Text.IndexOf("запад",StringComparison.Ordinal);
                box.Select(phrase,5);Invoke(editor,"ToggleItalic");
                if(!box.SelectionFont.Italic||!box.Modified)throw new Exception("Editor style was not marked as modified");
                Invoke(editor,"Export",false);
            }
            if(!new Library(dir).Settings.Conversion.Number)throw new Exception("Conversion settings not saved");
            var converted=lib.List().First(b=>b.name.EndsWith(".epub"));
            using(var reader=new Reading(lib,converted)){
                LoadOffscreen(reader);
                for(int i=0;i<200&&!Field<bool>(reader,"ready");i++){Application.DoEvents();Thread.Sleep(10);}
                Shot(reader,"chapter-read");
                var convertedText=Field<string>(reader,"text");
                var italics=Field<FlowBook>(reader,"flow").Blocks.Where(b=>b.Italics!=null).SelectMany(b=>b.Italics).Select(r=>convertedText.Substring(r.First,r.Length)).ToArray();
                if(!italics.Contains("запад")||!italics.Contains("астролябия"))throw new Exception("Saved italic ranges incorrect "+string.Join(" | ",italics));
                reader.Controls.OfType<Button>().Single(b=>b.Text=="Скрыть").PerformClick();
                var notice=Field<Label>(reader,"hint");
                if(!Field<bool>(reader,"quiet")||notice==null||!notice.Visible)throw new Exception("Reading mode notice is missing");
                Shot(reader,"reading-mode");
                for(int n=0;n<115&&notice.Visible;n++){Application.DoEvents();Thread.Sleep(20);}
                if(notice.Visible)throw new Exception("Reading mode notice did not disappear");
                reader.Controls.OfType<Button>().Single(b=>b.AccessibleName=="Выйти из режима чтения").PerformClick();
                if(Field<bool>(reader,"quiet"))throw new Exception("Cannot exit reading mode");
                Application.DoEvents();
                var back=reader.Controls.OfType<Button>().First(b=>b.Text=="‹");
                CheckArrow(reader,back,Keys.Left,0);
                CheckArrow(reader,back,Keys.Right,1);
                CheckArrow(reader,Field<TextBox>(reader,"number"),Keys.Left,1);
                CheckArrow(reader,back,Keys.Control|Keys.Left,1);
                CheckArrow(reader,Field<TrackBar>(reader,"rail"),Keys.Left,0);
                CheckNoteInk(reader,false);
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
                Shot(reader,"night-read");CheckNoteInk(reader,true);
                Invoke(reader,"ShowFootnote","1. Старинный угломерный прибор.");Shot(reader,"night-note");
            }
            using(var prefs=new Prefs(lib)){
                LoadOffscreen(prefs);
                var picker=Field<ComboBox>(prefs,"picker");
                if(picker.Items.Count!=7)throw new Exception("Missing book presets");
                for(int n=1;n<picker.Items.Count;n++){picker.SelectedIndex=n;Application.DoEvents();}
                if(Field<ComboBox>(prefs,"font").Text!="OpenDyslexic")throw new Exception("OpenDyslexic missing");
                foreach(bool bold in new[]{false,true}){
                    using(var f=Sheet.FontOf("OpenDyslexic",21,bold))
                    using(var italic=new Font(f,f.Style|FontStyle.Italic)){
                        if(f.Name!="OpenDyslexic"||italic.Name!=f.Name||!italic.Italic||italic.Bold!=bold)
                            throw new Exception("Private font fallback: "+f.Name+" / "+italic.Name);
                    }
                }
                Shot(prefs,"opendyslexic");
                picker.SelectedIndex=3;
                Field<NumericUpDown>(prefs,"gap").Value=5;
                Field<TextBox>(prefs,"name").Text="Пример";
                Invoke(prefs,"SavePreset");
                if(picker.Text!="Пример")throw new Exception("Preset not selected");
                Shot(prefs,"preset");
                prefs.Controls.OfType<Button>().Single(c=>c.Text=="Сохранить").PerformClick();
            }
            var restored=new Library(dir);
            if(restored.Settings.People[0].Presets.Count!=1||restored.Settings.People[1].Presets.Count!=0||restored.Settings.People[0].Gap!=5)throw new Exception("Preset not isolated");
            using(var reader=new Reading(lib,first)){
                LoadOffscreen(reader);
                for(int i=0;i<200&&!Field<bool>(reader,"ready");i++){Application.DoEvents();Thread.Sleep(10);}
                var pages=Field<FlowLayout>(reader,"layout").Pages;
                if(pages.Count<2||pages.SelectMany(list=>list).Sum(row=>row.Count)!=Field<string>(reader,"text").Length)throw new Exception("Spacing dropped text");
                Shot(reader,"styled-text");
            }
            var person=lib.Settings.People[lib.Settings.Who];
            person.Face="OpenDyslexic";person.Size=21;person.Gap=4;person.Margin=10;
            using(var reader=new Reading(lib,converted)){
                LoadOffscreen(reader);
                for(int i=0;i<200&&!Field<bool>(reader,"ready");i++){Application.DoEvents();Thread.Sleep(10);}
                Invoke(reader,"Turn",0);
                if(Field<Font>(reader,"readingFont").Name!="OpenDyslexic")throw new Exception("Reader font fallback");
                Shot(reader,"opendyslexic-book");
                var flow=Field<FlowLayout>(reader,"layout");
                if(flow.Targets.Count==0)throw new Exception("OpenDyslexic lost the note target");
                Invoke(reader,"ShowFootnote","Астролябия — старинный угломерный прибор.");
                Shot(reader,"opendyslexic-note");
            }
            Console.WriteLine("OK 6 typography presets, OpenDyslexic styles, per-reader save, adjustable leading, PDF italic text, manual italics and EPUB roundtrip.");
            Console.WriteLine("OK reading mode toast and exit icon.");
            Console.WriteLine("OK keyboard arrows on buttons and slider, input cursor, day and night reference digits.");
            Console.WriteLine("OK click on note, dismissal, theme persistence and converter settings.");
            Console.WriteLine("OK Windows UI, reader switching, turn, bookmark, saved position and independent second reader, PDF preview.");
        }finally{if(Directory.Exists(dir))Directory.Delete(dir,true);}
    }
}
