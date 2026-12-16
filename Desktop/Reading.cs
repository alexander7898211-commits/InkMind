using System;
using System.IO;
using System.Linq;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Collections.Generic;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace InkMind {
public sealed class Reading:Sheet {
    readonly Item book;
    readonly Place current;
    readonly string type;
    string text="";
    int index=0,total=1;
    readonly List<int> starts=new List<int>();
    PdfBook pdf;
    Bitmap image;
    PaperPanel page;
    Font readingFont;
    Rectangle area;
    Button flag;
    Label count;
    TextBox number;
    TrackBar rail;
    bool ready,quiet,making;
    double zoom=1;
    int serial=0;
    readonly StringFormat style=new StringFormat(StringFormat.GenericTypographic){FormatFlags=StringFormatFlags.LineLimit|StringFormatFlags.MeasureTrailingSpaces};
    public Reading(Library library,Item item):base(library,library.Settings.Title(item)+"   ·   InkMind",1120,820){
        book=item;type=Library.Format(item.name);current=Person.At(item);
        MinimumSize=new Size(942,602);Width=Math.Min(Width,Screen.PrimaryScreen.WorkingArea.Width-18);Height=Math.Min(Height,Screen.PrimaryScreen.WorkingArea.Height-20);
        LabelAt("Открываю книгу…",50,55,600,52,24,true);
        Shown+=OpenBook;
        SizeChanged+=(s,e)=>{if(ready&&!making&&WindowState!=FormWindowState.Minimized)LayoutPage();};
        FormClosing+=(s,e)=>{if(ready)try{Save();}catch(Exception ex){Error(ex);}};
        FormClosed+=(s,e)=>{serial++;if(pdf!=null)pdf.Dispose();if(image!=null)image.Dispose();if(readingFont!=null)readingFont.Dispose();style.Dispose();};
        KeyDown+=(s,e)=>{
            if(e.KeyCode==Keys.Escape){if(quiet){quiet=false;LayoutPage();}else Close();return;}
            if(e.Control&&e.KeyCode==Keys.F&&text.Length>0){FindText();e.SuppressKeyPress=true;return;}
            if(number!=null&&number.Focused)return;
            if(e.KeyCode==Keys.Right||e.KeyCode==Keys.PageDown||e.KeyCode==Keys.Space){Turn(index+1);e.SuppressKeyPress=true;}
            if(e.KeyCode==Keys.Left||e.KeyCode==Keys.PageUp){Turn(index-1);e.SuppressKeyPress=true;}
        };
        MouseWheel+=(s,e)=>{if(!ready||zoom>1)return;Turn(index+(e.Delta<0?1:-1));};
    }
    async void OpenBook(object sender,EventArgs e){
        try{
            string path=lib.PathOf(book);
            if(type=="pdf"){pdf=await PdfBook.Open(path);total=(int)pdf.Document.PageCount;}
            else if(BookIO.IsImage(type)){image=await BookIO.ImageFile(path);}
            else {
                text=(type=="rtf"?BookIO.Read(path):await Task.Run(()=>BookIO.Read(path))).Replace("\r\n","\n").Replace('\r','\n').Trim();
                if(text.Length==0)throw new InvalidDataException("Нет читаемого текста.");
            }
            if(IsDisposed)return;
            ready=true;LayoutPage();
        }catch(Exception ex){if(!IsDisposed){Error(ex);Close();}}
    }
    void LayoutPage(){
        making=true;SuspendLayout();ClearPage();Theme();
        try{
            int h=quiet?12:75;
            page=Place(new PaperPanel{BackColor=Paper},0,h,W,H-h-77);
            page.Paint+=DrawPage;
            page.MouseClick+=(s,e)=>{
                if(e.X<page.Width*0.25)Turn(index-1);
                else if(e.X>page.Width*0.75)Turn(index+1);
                else {quiet=!quiet;LayoutPage();}
            };
            if(!quiet){
                ButtonAt("‹  Полка",19,16,94,Close);
                LabelAt(Settings.Title(book),131,16,W-693,40,19,true);
                int x=W-554;
                flag=ButtonAt("Закладка",x,16,110,ToggleBookmark);
                ButtonAt("Заметки",x+119,16,98,Notes);
                ButtonAt("−",x+226,16,42,()=>ScaleBy(-1));
                ButtonAt("+",x+272,16,42,()=>ScaleBy(1));
                ButtonAt("Aa",x+323,16,57,()=>{using(var dialog=new Prefs(lib))if(dialog.ShowDialog(this)==DialogResult.OK)LayoutPage();});
                ButtonAt(type=="pdf"?"EPUB":"•••",x+389,16,52,More);
                ButtonAt("Скрыть",x+450,16,85,()=>{quiet=true;LayoutPage();});
            }
            ButtonAt("‹",22,H-57,53,()=>Turn(index-1));
            ButtonAt("›",W-75,H-57,53,()=>Turn(index+1));
            count=LabelAt("",W-209,H-57,126,40,14,false,Muted);
            number=Field("",95,H-51,74);
            number.KeyDown+=(s,e)=>{if(e.KeyCode==Keys.Return){int n;if(Int32.TryParse(number.Text,out n)){Turn(n-1);page.Focus();}e.SuppressKeyPress=true;}};
            rail=Place(new TrackBar{Minimum=0,Maximum=0,TickStyle=TickStyle.None,AutoSize=false,BackColor=Paper,TabStop=false},188,H-50,W-420,35);
            rail.Scroll+=(s,e)=>{if(rail.Value!=index)Turn(rail.Value);};
            if(text.Length>0)Paginate();
            rail.Maximum=Math.Max(0,total-1);
            Turn(PageOf(current.Position));page.Focus();
        }finally{making=false;ResumeLayout();Invalidate();}
    }
    void Paginate(){
        if(readingFont!=null)readingFont.Dispose();readingFont=FontOf(Person.Face,Person.Size);
        int width=Math.Min(808,page.Width-172);
        area=new Rectangle((page.Width-width)/2,26,width,page.Height-49);
        starts.Clear();
        int offset=0;
        using(var g=page.CreateGraphics()){
            while(offset<text.Length){
                starts.Add(offset);
                int fit,lines;
                g.MeasureString(text.Substring(offset,Math.Min(12000,text.Length-offset)),readingFont,area.Size,style,out fit,out lines);
                if(fit<=0)throw new InvalidOperationException("Увеличьте окно.");
                if(fit>1&&char.IsHighSurrogate(text[offset+fit-1]))fit--;
                offset+=fit;
                while(offset<text.Length&&text[offset]=='\n')offset++;
            }
        }
        total=starts.Count;
    }
    int PageOf(int position){
        if(starts.Count==0)return position;
        var found=starts.BinarySearch(position);
        return found>=0?found:Math.Max(0,~found-1);
    }
    int Position{get{return starts.Count==0?index:starts[index];}}
    void Save(){current.Position=Position;current.Total=text.Length>0?text.Length:total;current.Last=DateTime.UtcNow;lib.Save();}
    void Turn(int n){
        if(!ready||total<1)return;
        index=Math.Max(0,Math.Min(total-1,n));number.Text=(index+1).ToString();rail.Value=index;
        count.Text="из "+total+"   ·   "+(int)Math.Round((index+1)*100.0/total)+" %";
        if(!quiet)flag.Text=IsFlagged()?"✓ Закладка":"Закладка";
        Save();
        if(pdf!=null)RefreshPdf();
        page.Invalidate();
    }
    async void RefreshPdf(){
        int key=++serial;
        try{
            if(image!=null){image.Dispose();image=null;}
            var bitmap=await pdf.Page(index,Math.Min(2800,(int)(page.Width*1.65*zoom)));
            if(key!=serial||IsDisposed){bitmap.Dispose();return;}
            image=bitmap;page.Invalidate();
        }catch(Exception ex){if(!IsDisposed&&key==serial)Error(ex);}
    }
    protected override void OnPaintBackground(PaintEventArgs e){
        e.Graphics.Clear(Paper);if(!quiet)Line(e.Graphics,Rule,26,69,W-26,69);Line(e.Graphics,Rule,26,H-73,W-26,H-73);
    }
    void DrawPage(object sender,PaintEventArgs e){
        var g=e.Graphics;
        if(starts.Count>index){
            int n=(index==starts.Count-1?text.Length:starts[index+1])-Position;
            using(var b=new SolidBrush(Ink))g.DrawString(text.Substring(Position,n),readingFont,b,area,style);
        }else if(image!=null){
            double s=Math.Min((page.Width-46.0)/image.Width,(page.Height-18.0)/image.Height)*zoom;
            int w=(int)(image.Width*s),h=(int)(image.Height*s);
            if(zoom>1){
                page.AutoScroll=true;page.AutoScrollMinSize=new Size(w+30,h+20);
            }else if(page.AutoScroll){page.AutoScrollMinSize=Size.Empty;page.AutoScroll=false;}
            int x=Math.Max(12,(page.ClientSize.Width-w)/2)+page.AutoScrollPosition.X;
            int y=Math.Max(7,(page.ClientSize.Height-h)/2)+page.AutoScrollPosition.Y;
            g.InterpolationMode=InterpolationMode.HighQualityBicubic;g.DrawImage(image,x,y,w,h);
        }
    }
    void ScaleBy(int delta){
        if(text.Length>0){Person.Size=Math.Max(15,Math.Min(40,Person.Size+delta));LayoutPage();}
        else {zoom=Math.Max(1,Math.Min(4,zoom+delta*0.4));if(pdf!=null)RefreshPdf();page.Invalidate();}
    }
    bool IsFlagged(){return current.Marks.Any(m=>m.Flag&&PageOf(m.Position)==index);}
    void ToggleBookmark(){
        if(IsFlagged())current.Marks.RemoveAll(m=>m.Flag&&PageOf(m.Position)==index);
        else current.Marks.Add(new Mark{Flag=true,Position=Position,Text=text.Length==0?"Страница "+(index+1):text.Substring(Position,Math.Min(58,text.Length-Position)).Replace('\n',' ')});
        flag.Text=IsFlagged()?"✓ Закладка":"Закладка";Save();
    }
    void Notes(){
        using(var dialog=new NoteDialog(lib,current,Position,PageOf)){
            dialog.ShowDialog(this);
            Turn(dialog.Jump<0?index:PageOf(dialog.Jump));
        }
    }
    void More(){
        var menu=new ContextMenuStrip();
        if(text.Length>0)menu.Items.Add("Найти в книге    Ctrl+F",null,(s,e)=>FindText());
        if(type=="pdf")menu.Items.Add("Преобразовать в EPUB…",null,(s,e)=>{using(var d=new ConvertDialog(lib,book))d.ShowDialog(this);});
        menu.Items.Add("Перейти в начало",null,(s,e)=>Turn(0));
        menu.Items.Add("К последней странице",null,(s,e)=>Turn(total-1));
        menu.Show(this,new Point(W-288,64));
    }
    string term="";
    int hit=-1;
    void FindText(){
        if(text.Length==0)return;
        using(var form=new Form{Text="Найти в книге",ClientSize=new Size(480,104),StartPosition=FormStartPosition.CenterParent,FormBorderStyle=FormBorderStyle.FixedDialog,BackColor=Paper,MinimizeBox=false,MaximizeBox=false}){
            var field=new TextBox{Left=24,Top=34,Width=301,Font=Font,Text=term};
            var button=new Button{Text="Найти далее",Left=338,Top=29,Width=124,Height=37,DialogResult=DialogResult.OK};
            form.Controls.AddRange(new Control[]{field,button});form.AcceptButton=button;
            if(form.ShowDialog(this)!=DialogResult.OK||String.IsNullOrWhiteSpace(field.Text))return;
            int offset=term==field.Text&&hit>=0?hit+1:Position;
            term=field.Text;hit=text.IndexOf(term,offset,StringComparison.CurrentCultureIgnoreCase);
            if(hit<0)hit=text.IndexOf(term,StringComparison.CurrentCultureIgnoreCase);
            if(hit>=0)Turn(PageOf(hit));else MessageBox.Show(this,"Совпадений нет.");
        }
    }
}
public sealed class NoteDialog:Sheet {
    public int Jump=-1;
    public NoteDialog(Library library,Place entry,int position,Func<int,int> page):base(library,"Закладки и заметки",735,540){
        AsDialog();
        LabelAt("Закладки и заметки",24,15,470,55,27,true);
        LabelAt(Person.Name,532,22,176,40,14,false,Muted);
        var list=Place(new ListBox{BackColor=White,ForeColor=Ink,BorderStyle=BorderStyle.FixedSingle,IntegralHeight=false},25,85,297,355);
        var note=Place(new TextBox{Multiline=true,MaxLength=50000,ScrollBars=ScrollBars.Vertical,Font=FontOf("Georgia",17),BackColor=White,ForeColor=Ink,BorderStyle=BorderStyle.FixedSingle},340,126,365,314);
        var anchor=LabelAt("",339,84,357,31,15,false,Muted);
        var items=entry.Marks.OrderBy(m=>m.Position).ToList();
        Action refresh=()=>{list.Items.Clear();list.Items.Add("＋   Заметка на этой странице");foreach(var m in items)list.Items.Add((page(m.Position)+1)+"   "+m.ToString().Replace("\n"," "));list.SelectedIndex=0;};
        list.SelectedIndexChanged+=(s,e)=>{
            var m=list.SelectedIndex>0?items[list.SelectedIndex-1]:null;
            note.Text=m==null?"":m.Text;anchor.Text=(m!=null&&m.Flag?"Закладка":"Заметка")+"   ·   Стр. "+(page(m==null?position:m.Position)+1);
        };
        refresh();
        Action go=()=>{if(list.SelectedIndex>0){Jump=items[list.SelectedIndex-1].Position;Close();}};
        list.DoubleClick+=(s,e)=>go();
        ButtonAt("Перейти",25,466,123,go);
        ButtonAt("Удалить",158,466,128,()=>{
            if(list.SelectedIndex<=0||MessageBox.Show(this,"Удалить выбранную запись?","Заметки",MessageBoxButtons.YesNo)!=DialogResult.Yes)return;
            var m=items[list.SelectedIndex-1];entry.Marks.Remove(m);items.Remove(m);lib.Save();refresh();
        });
        ButtonAt("Закрыть",399,466,132,Close);
        ButtonAt("Сохранить",544,466,161,()=>{
            if(String.IsNullOrWhiteSpace(note.Text))return;
            if(list.SelectedIndex>0)items[list.SelectedIndex-1].Text=note.Text;
            else entry.Marks.Add(new Mark{Position=position,Text=note.Text});
            lib.Save();Close();
        },true);
    }
}
}
