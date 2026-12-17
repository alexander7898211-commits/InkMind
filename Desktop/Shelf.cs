using System;
using System.IO;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;
using System.Linq;
using System.Collections.Generic;
using System.Threading.Tasks;
using System.Diagnostics;
using System.Net.NetworkInformation;
using System.Reflection;
using System.Threading;

namespace InkMind {
public sealed class Shelf:Sheet {
    readonly HomeServer server;
    readonly System.Windows.Forms.Timer rebinding=new System.Windows.Forms.Timer{Interval=1400};
    void NetworkChanged(object sender,EventArgs args){
        if(!IsHandleCreated||IsDisposed)return;
        try{BeginInvoke(new Action(()=>{
            if(!IsDisposed){rebinding.Stop();rebinding.Start();}
        }));}catch(InvalidOperationException){}
    }
    void RestoreNetwork(){
        rebinding.Stop();
        if(!server.Running && string.IsNullOrEmpty(Settings.RememberNetwork))return;
        try{
            var addresses=Address.Local();
            if(server.Running && addresses.Any(a=>a.IP.ToString()==server.AddressText&&a.Profile==server.Profile&&a.Profile!=""))return;
            server.Stop();
            var saved=addresses.FirstOrDefault(a=>a.Network!=""&&a.Network==Settings.RememberNetwork);
            if(saved!=null)server.Start(saved);
        }catch(Exception){server.Stop();}
        Invalidate();
    }
    void Confirm(Approval request){
        try{
            BeginInvoke(new Action(()=>{
                if(!request.Active||IsDisposed){request.Decide(false);return;}
                if(WindowState==FormWindowState.Minimized)WindowState=FormWindowState.Normal;
                using(var dialog=new AccessDialog(lib,request))dialog.ShowDialog(Form.ActiveForm??this);
            }));
        }catch(InvalidOperationException){request.Decide(false);}
    }
    readonly Image emblem;
    readonly Dictionary<string,Bitmap> art=new Dictionary<string,Bitmap>();
    List<Item> books=new List<Item>(),visible=new List<Item>();
    readonly HashSet<string> tried=new HashSet<string>();
    int tab=0;
    string query="",folder="";
    PaperPanel catalog;
    Label count,notice;
    TextBox search;
    bool building;
    bool loading,again;
    string filter="Все подборки";
    readonly string[] tabs={"Все книги","Избранное","Читаю","С заметками"};
    readonly string[] icons={"\uE8F1","\uE734","\uE82D","\uE70B"};
    public Shelf(Library library):base(library,"InkMind   ·   Семейная библиотека",1180,800){
        StartPosition=FormStartPosition.CenterScreen;
        MinimumSize=new Size(994,644);
        Width=Math.Min(Width,Screen.PrimaryScreen.WorkingArea.Width-24);Height=Math.Min(Height,Screen.PrimaryScreen.WorkingArea.Height-20);
        server=new HomeServer(lib){OnRequest=Confirm};
        rebinding.Tick+=(s,e)=>RestoreNetwork();
        using(var s=Assembly.GetExecutingAssembly().GetManifestResourceStream("InkMind.png"))
        using(var raw=Image.FromStream(s))emblem=new Bitmap(raw,94,94);
        lib.Changed+=FromNetwork;
        AllowDrop=true;
        DragEnter+=(s,e)=>{if(e.Data.GetDataPresent(DataFormats.FileDrop))e.Effect=DragDropEffects.Copy;};
        DragDrop+=(s,e)=>Add((string[])e.Data.GetData(DataFormats.FileDrop));
        Shown+=(s,e)=>{NetworkChange.NetworkAddressChanged+=NetworkChanged;RestoreNetwork();RefreshBooks();};
        Disposed+=(s,e)=>{NetworkChange.NetworkAddressChanged-=NetworkChanged;rebinding.Dispose();};
        FormClosing+=(s,e)=>{lib.Changed-=FromNetwork;server.Dispose();try{lib.Save();}catch(Exception ex){Error(ex);}};
        FormClosed+=(s,e)=>{foreach(var cover in art.Values)cover.Dispose();emblem.Dispose();};
        ResizeEnd+=(s,e)=>ShowShelf();
        SizeChanged+=(s,e)=>{if(IsHandleCreated&&WindowState!=FormWindowState.Minimized&&!building)ShowShelf();};
        KeyDown+=(s,e)=>{if(e.KeyCode==Keys.F5)RefreshBooks();if(e.Control&&e.KeyCode==Keys.F)search.Focus();};
        ShowShelf();
    }
    void FromNetwork(){if(IsHandleCreated&&!IsDisposed)BeginInvoke(new Action(RefreshBooks));}
    async void RefreshBooks(){
        if(loading){again=true;return;}loading=true;
        try{
            do{
                again=false;var result=await Task.Run(()=>lib.List());
                if(IsDisposed)return;
                books=result;
                string[] folders=books.Select(Settings.Folder).Where(x=>x!="").Distinct().OrderBy(x=>x).ToArray();
                if(folder!=""&&!folders.Contains(folder))folder="";
                ShowShelf();
                foreach(var book in books.ToArray()){
                    if(IsDisposed||again)break;
                    if(!tried.Add(book.hash))continue;
                    await Task.Run(()=>BookIO.Cover(lib,book));
                    if(!IsDisposed)catalog.Invalidate();
                }
            }while(again&&!IsDisposed);
        }catch(Exception ex){if(!IsDisposed)Error(ex);}finally{loading=false;}
    }
    void Nav(string symbol,string text,int top,bool select,Action tap){
        var b=ButtonAt("",16,top,180,tap,false,43);
        b.BackColor=select?Paper:Side;
        b.AccessibleName=text;
        b.Paint+=(s,e)=>{
            var c=select?Accent:Ink;
            Draw(e.Graphics,symbol,"Segoe MDL2 Assets",17,c,12,13,25,26);
            Draw(e.Graphics,text,"Segoe UI",15,c,43,10,135,28,select);
            if(select)Box(e.Graphics,Accent,0,9,3,25);
        };
    }
    void ShowShelf(){
        if(building||IsDisposed||W<900||H<500)return;
        building=true;SuspendLayout();ClearPage();Theme();
        try{
            LabelAt(tabs[tab],241,25,W-714,54,33,true);
            ButtonAt(Person.Theme==2?"Светлая тема":"Тёмная тема",W-458,31,133,()=>{SwitchTheme();ShowShelf();});
            ButtonAt("Обновить",W-312,31,111,RefreshBooks);
            ButtonAt("＋  Добавить книги",W-188,31,159,Choose,true);
            var who=SelectAt(Settings.People.Select(p=>p.Name).ToArray(),Settings.Who,22,101,168);
            who.SelectedIndexChanged+=(s,e)=>{Settings.Who=who.SelectedIndex;lib.Save();ShowShelf();};
            for(int i=0;i<tabs.Length;i++){int j=i;Nav(icons[j],tabs[j],159+j*49,j==tab,()=>{tab=j;query="";folder="";ShowShelf();});}
            Nav("\uE8B7","Папка книг",H-218,false,()=>Process.Start("explorer.exe","\""+lib.Books+"\""));
            Nav("\uE713","Настройки",H-169,false,()=>{using(var dialog=new Prefs(lib))if(dialog.ShowDialog(this)==DialogResult.OK)ShowShelf();});
            ButtonAt("Подключить iPad",20,H-108,171,()=>{using(var dialog=new PairDialog(lib,server))dialog.ShowDialog(this);Invalidate();},true,41);
            LabelAt("Поиск",242,105,58,32,14,false,Muted);
            search=Field(query,298,107,W-783);
            search.TextChanged+=(s,e)=>{query=search.Text;Filter();};
            int w=W-470;
            search.Width=w-313;
            var folders=new[]{filter}.Concat(books.Select(Settings.Folder).Where(x=>x!="").Distinct().OrderBy(x=>x)).ToArray();
            var choose=SelectAt(folders,Math.Max(0,Array.IndexOf(folders,folder)),w,106,155);
            choose.SelectedIndexChanged+=(s,e)=>{folder=choose.SelectedIndex==0?"":choose.Text;Filter();};
            var sort=SelectAt(new[]{"Недавние","По названию","По автору","Сначала новые"},Settings.Order,w+169,106,151);
            sort.SelectedIndexChanged+=(s,e)=>{Settings.Order=sort.SelectedIndex;lib.Save();Filter();};
            ButtonAt(Settings.Tiles?"Список":"Обложки",W-136,101,107,()=>{Settings.Tiles=!Settings.Tiles;lib.Save();Filter();},false,36);
            count=LabelAt("",242,151,300,30,13,false,Muted);
            notice=LabelAt("Правая кнопка по книге — действия",W-386,151,357,30,13,false,Muted);
            notice.TextAlign=ContentAlignment.MiddleRight;
            catalog=Place(new PaperPanel{BackColor=Paper,AutoScroll=true},220,193,W-220,H-200);
            catalog.Paint+=PaintCatalog;
            catalog.MouseClick+=Pick;catalog.Scroll+=(s,e)=>catalog.Invalidate();
            catalog.MouseWheel+=(s,e)=>catalog.Invalidate();
            Filter();
            if(books.Count==0){
                var button=ButtonAt("Выбрать файлы",(catalog.Width-190)/2,255,190,Choose,true,44);
                button.Parent=catalog;
                button.BringToFront();
            }
        }finally{ResumeLayout();building=false;Invalidate();}
    }
    static float Ascent(Font face){
        var family=face.FontFamily;
        return face.Size*family.GetCellAscent(face.Style)/family.GetEmHeight(face.Style);
    }
    void DrawWordmark(Graphics g){
        using(var pen=FontOf("Segoe Script",28))
        using(var mono=FontOf("Consolas",24,true))
        using(var text=new SolidBrush(Color.Black))
        using(var format=new StringFormat(StringFormat.GenericTypographic)){
            const float x=73,baseline=61;
            float width=g.MeasureString("ink",pen,200,format).Width;
            if(Person.Theme==2)Box(g,C("F0EDE4"),67,32,(int)Math.Ceiling(width+g.MeasureString("Mind",mono,200,format).Width)+12,38);
            g.DrawString("ink",pen,text,x,baseline-Ascent(pen),format);
            g.DrawString("Mind",mono,text,x+width,baseline-Ascent(mono),format);
        }
    }
    protected override void OnPaintBackground(PaintEventArgs e){
        var g=e.Graphics;g.Clear(Paper);Box(g,Side,0,0,211,H);Line(g,Person.Theme==2?C("A8A18F"):C("645C4F"),211,0,211,H);
        if(emblem!=null)g.DrawImage(emblem,21,31,40,40);
        DrawWordmark(g);
        Line(g,Rule,22,142,188,142);Line(g,Rule,242,87,W-29,87);
        if(server!=null){
            using(var brush=new SolidBrush(server.Running?C("608565"):Muted))g.FillEllipse(brush,29,H-41,7,7);
            Draw(g,server.Running?"Обмен включён":"Обмен выключен","Segoe UI",13,Muted,43,H-49,163,25);
        }
    }
    int Columns(){return Settings.Tiles?Math.Max(2,(catalog.Width-34)/196):1;}
    int Pitch(){return Settings.Tiles?315:102;}
    Rectangle Slot(int number){
        int columns=Columns(),w=(catalog.Width-38)/columns;
        return new Rectangle(11+number%columns*w,number/columns*Pitch()+catalog.AutoScrollPosition.Y,w,Pitch());
    }
    void Filter(){
        var view=books.Where(b=>{
            var p=Person.At(b);
            if(tab==1&&!p.Favorite||tab==2&&p.Last==default(DateTime)||tab==3&&p.Marks.Count==0)return false;
            if(folder!=""&&Settings.Folder(b)!=folder)return false;
            return (Settings.Title(b)+" "+Settings.Author(b)+" "+b.name).IndexOf(query.Trim(),StringComparison.CurrentCultureIgnoreCase)>=0;
        });
        if(Settings.Order==0)view=view.OrderByDescending(x=>Person.At(x).Last);
        if(Settings.Order==1)view=view.OrderBy(Settings.Title);
        if(Settings.Order==2)view=view.OrderBy(Settings.Author).ThenBy(Settings.Title);
        if(Settings.Order==3)view=view.OrderByDescending(x=>File.GetCreationTimeUtc(lib.PathOf(x)));
        visible=view.ToList();count.Text="Книг на полке   "+visible.Count+" / "+books.Count;
        catalog.AutoScrollPosition=new Point(0,0);
        catalog.AutoScrollMinSize=new Size(0,Pitch()*((visible.Count+Columns()-1)/Columns()));
        catalog.Invalidate();
    }
    Bitmap Art(Item book){
        Bitmap img;
        if(!art.TryGetValue(book.hash,out img)){
            var path=Path.Combine(lib.Cache,book.hash+".jpg");
            if(File.Exists(path))try{
                using(var temp=new Bitmap(path))img=new Bitmap(temp);
                if(art.Count>=80){var oldest=art.Keys.First();art[oldest].Dispose();art.Remove(oldest);}
                art[book.hash]=img;
            }catch(Exception){}
        }
        return img;
    }
    void DrawCover(Graphics g,Item book,int x,int y,int w,int h){
        var image=Art(book);
        Box(g,Color.FromArgb(16,Ink),x+3,y+5,w,h);Box(g,Color.FromArgb(20,Ink),x+1,y+2,w,h);
        if(image!=null){g.DrawImage(image,x,y,w,h);return;}
        string[] cloth={"36514E","763947","474C61","8A6641","545A42","48403D"};
        Color bg=C(cloth[Convert.ToInt32(book.hash.Substring(0,2),16)%cloth.Length]),pale=C("F4E9CD");
        Box(g,bg,x,y,w,h);Box(g,Color.FromArgb(35,0,0,0),x+3,y,4,h);
        if(w<80){Draw(g,Library.Format(book.name).ToUpper(),"Georgia",10,pale,x+5,y+h/2-5,w-7,18,false,true);return;}
        using(var pen=new Pen(Color.FromArgb(98,pale))){
            g.DrawRectangle(pen,x+13,y+11,w-23,h-22);
            var border=g.Save();g.SetClip(new Rectangle(x+14,y+h-79,w-24,67));
            for(int i=0;i<9;i++)g.DrawArc(pen,x-w/5+i*4,y+h-63+i*3,w*6/5,92,190,154);
            g.Restore(border);
        }
        Draw(g,Library.Format(book.name).ToUpper(),"Segoe UI",10,pale,x+8,y+22,w-11,21,false,true);
        int pts=19;
        string title=Settings.Title(book);
        string longest=title.Split(' ').OrderByDescending(s=>s.Length).First();
        while(pts>12){
            using(var face=FontOf("Georgia",pts))if(g.MeasureString(longest,face).Width<=w-32)break;
            pts--;
        }
        Draw(g,title,"Georgia",pts,pale,x+18,y+56,w-32,h-115,false,true);
    }
    void PaintCatalog(object sender,PaintEventArgs e){
        var g=e.Graphics;g.SmoothingMode=SmoothingMode.AntiAlias;g.InterpolationMode=InterpolationMode.HighQualityBicubic;
        if(visible.Count==0){
            int w=catalog.ClientSize.Width;
            if(books.Count==0){
                g.DrawImage(emblem,(w-78)/2,43,78,78);
                Draw(g,"Семейная библиотека","Georgia",28,Ink,10,142,w-20,47,false,true);
                Draw(g,"Перетащите книги сюда или добавьте их с iPad.","Segoe UI",16,Muted,15,198,w-30,39,false,true);
            }else Draw(g,"В этой подборке пока нет книг","Georgia",23,Muted,12,120,w-24,48,false,true);
            return;
        }
        for(int i=0;i<visible.Count;i++){
            var rect=Slot(i);if(rect.Bottom<0||rect.Top>catalog.Height)continue;
            var book=visible[i];var place=Person.At(book);int x=rect.X+12,y=rect.Y+9;
            int w=Settings.Tiles?Math.Min(157,rect.Width-33):55,h=Settings.Tiles?208:78;
            if(Settings.Tiles)x=rect.X+(rect.Width-w)/2;
            DrawCover(g,book,x,y,w,h);
            int tx=Settings.Tiles?x:x+80,ty=Settings.Tiles?y+h+14:y+10;
            int room=Settings.Tiles?w+5:rect.Width-290;
            Draw(g,Settings.Title(book),"Georgia",Settings.Tiles?16:19,Ink,tx-2,ty,room,Settings.Tiles?42:32);
            string author=Settings.Author(book);
            string format=Library.Format(book.name).ToUpper();
            Draw(g,author==""?format:author+"   ·   "+format,"Segoe UI",12,Muted,tx,ty+(Settings.Tiles?44:34),room,23);
            if(place.Favorite){
                Box(g,Accent,x+w-24,y-1,19,27);Draw(g,"★","Segoe UI Symbol",13,Color.White,x+w-24,y+3,19,20,false,true);
            }
            if(place.Last!=default(DateTime)){
                double ratio=Math.Max(0,Math.Min(1,place.Position/(double)Math.Max(1,place.Total)));
                int px=Settings.Tiles?x:rect.Right-165,py=Settings.Tiles?y+h+3:y+47,pw=Settings.Tiles?w:134;
                Box(g,Rule,px,py,pw,3);Box(g,Accent,px,py,(int)Math.Max(3,pw*ratio),3);
                if(!Settings.Tiles)Draw(g,"Прочитано "+(int)(100*ratio)+" %","Segoe UI",13,Muted,px,py-26,147,22);
            }
            if(!Settings.Tiles)Line(g,Rule,x,rect.Bottom-3,rect.Right-8,rect.Bottom-3);
        }
    }
    void Pick(object sender,MouseEventArgs e){
        for(int n=0;n<visible.Count;n++)if(Slot(n).Contains(e.Location)){
            var book=visible[n];
            if(e.Button==MouseButtons.Left)Open(book);else MenuFor(book,e.Location);
            return;
        }
    }
    void MenuFor(Item book,Point point){
        var m=new ContextMenuStrip{Font=Font,BackColor=Paper,ForeColor=Ink};
        var place=Person.At(book);
        m.Items.Add("Читать",null,(s,e)=>Open(book));
        m.Items.Add(place.Favorite?"Убрать из избранного":"В избранное",null,(s,e)=>{place.Favorite=!place.Favorite;lib.Save();Filter();});
        m.Items.Add("Карточка и подборка",null,(s,e)=>{using(var dialog=new CardInfo(lib,book))if(dialog.ShowDialog(this)==DialogResult.OK)ShowShelf();});
        if(Library.Format(book.name)=="pdf")m.Items.Add("Преобразовать в EPUB…",null,(s,e)=>{using(var d=new ConvertDialog(lib,book))if(d.ShowDialog(this)==DialogResult.OK)RefreshBooks();});
        m.Items.Add("Показать оригинал",null,(s,e)=>Process.Start("explorer.exe","/select,\""+lib.PathOf(book)+"\""));
        m.Items.Add(new ToolStripSeparator());
        m.Items.Add("Убрать с общей полки",null,(s,e)=>{
            if(MessageBox.Show(this,"Перенести файл в архив на ПК? Личные записи и уже скачанные книги останутся.","Архив",MessageBoxButtons.YesNo)==DialogResult.Yes){
                try{lib.Archive(book);RefreshBooks();}catch(Exception ex){Error(ex);}
            }
        });
        m.Closed+=(s,e)=>BeginInvoke(new Action(m.Dispose));m.Show(catalog,point);
    }
    void Open(Item book){
        try{using(var reader=new Reading(lib,book))reader.ShowDialog(this);ShowShelf();}
        catch(Exception ex){Error(ex);}
    }
    void Choose(){
        using(var f=new OpenFileDialog{Title="Добавить в семейную библиотеку",Multiselect=true,Filter="Книги и документы|"+string.Join(";",Library.Types.Select(t=>"*."+t))}){
            if(f.ShowDialog(this)==DialogResult.OK)Add(f.FileNames);
        }
    }
    async void Add(string[] paths){
        if(paths.Length==0)return;
        if(server.Running&&MessageBox.Show(this,"Добавить выбранные файлы в общую библиотеку для подключённых iPad?","Общая полка",MessageBoxButtons.OKCancel)!=DialogResult.OK)return;
        var errors=new List<string>();
        foreach(var path in paths){
            try{await Task.Run(()=>lib.Add(path));}catch(Exception ex){errors.Add(Path.GetFileName(path)+" · "+ex.Message);}
        }
        if(IsDisposed)return;
        RefreshBooks();
        if(errors.Count>0)MessageBox.Show(this,string.Join("\n",errors.Take(5)),"Не удалось добавить");
    }
}
}
