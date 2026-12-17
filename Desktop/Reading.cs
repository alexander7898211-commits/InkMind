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
    readonly string preview;
    readonly FlowBook flow=new FlowBook();
    FlowLayout layout;
    Panel footnote;
    bool invertPdf=true;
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
    readonly Timer focusHint=new Timer{Interval=1800};
    Label hint;
    double zoom=1;
    int serial=0;
    readonly StringFormat style=new StringFormat(StringFormat.GenericTypographic){FormatFlags=StringFormatFlags.LineLimit|StringFormatFlags.MeasureTrailingSpaces};
    public Reading(Library library,Item item,string previewFile=null):base(library,library.Settings.Title(item)+"   ·   InkMind",1120,820){
        book=item;type=Library.Format(item.name);preview=previewFile;current=preview==null?Person.At(item):new Place();
        MinimumSize=new Size(942,602);Width=Math.Min(Width,Screen.PrimaryScreen.WorkingArea.Width-18);Height=Math.Min(Height,Screen.PrimaryScreen.WorkingArea.Height-20);
        LabelAt("Открываю книгу…",50,55,600,52,24,true);
        focusHint.Tick+=(s,e)=>{focusHint.Stop();if(hint!=null&&!hint.IsDisposed)hint.Visible=false;};
        Disposed+=(s,e)=>focusHint.Dispose();
        Shown+=OpenBook;
        SizeChanged+=(s,e)=>{if(ready&&!making&&WindowState!=FormWindowState.Minimized)LayoutPage();};
        FormClosing+=(s,e)=>{if(ready)try{Save();}catch(Exception ex){Error(ex);}};
        Disposed+=(s,e)=>{if(layout!=null)layout.Dispose();};
        FormClosed+=(s,e)=>{serial++;if(pdf!=null)pdf.Dispose();if(image!=null)image.Dispose();if(readingFont!=null)readingFont.Dispose();style.Dispose();};
        KeyDown+=(s,e)=>{
            if(e.KeyCode==Keys.Escape){if(footnote!=null){HideFootnote();return;}if(quiet)SetQuiet(false);else Close();return;}
            if(e.Control&&e.KeyCode==Keys.F&&text.Length>0){FindText();e.SuppressKeyPress=true;return;}
            if(EditingText || e.Modifiers!=Keys.None)return;
            if(e.KeyCode==Keys.PageDown||e.KeyCode==Keys.Space){Turn(index+1);e.SuppressKeyPress=true;}
            if(e.KeyCode==Keys.PageUp){Turn(index-1);e.SuppressKeyPress=true;}
        };
        MouseWheel+=(s,e)=>{if(footnote!=null||!ready||zoom>1)return;Turn(index+(e.Delta<0?1:-1));};
    }
    bool EditingText {get{return ActiveControl is TextBoxBase || (number!=null&&number.ContainsFocus);}}
    // WinForms may consume Left/Right for focus navigation before KeyDown.
    protected override bool ProcessCmdKey(ref Message msg,Keys keyData){
        if(ready&&!making&&!EditingText&&(keyData==Keys.Left||keyData==Keys.Right)){
            int next=index+(keyData==Keys.Right?1:-1);
            if(next>=0&&next<total)Turn(next);
            return true;
        }
        return base.ProcessCmdKey(ref msg,keyData);
    }
    async void OpenBook(object sender,EventArgs e){
        try{
            string path=preview??lib.PathOf(book);
            if(type=="pdf"){pdf=await PdfBook.Open(path);total=(int)pdf.Document.PageCount;}
            else if(BookIO.IsImage(type)){image=await BookIO.ImageFile(path);}
            else {
                text=(type=="rtf"?BookIO.Read(path):await Task.Run(()=>BookIO.Read(path,flow))).Replace("\r\n","\n").Replace('\r','\n').Trim();
                if(flow.Blocks.Count>0 && (flow.Blocks[0].Start!=0 || flow.Blocks.Last().Start+flow.Blocks.Last().Length!=text.Length))flow.Blocks.Clear();
                if(text.Length==0)throw new InvalidDataException("Нет читаемого текста.");
            }
            if(IsDisposed)return;
            ready=true;LayoutPage();
        }catch(Exception ex){if(!IsDisposed){Error(ex);Close();}}
    }
    void SetQuiet(bool active){
        focusHint.Stop();
        quiet=active;
        if(active)focusHint.Start();
        LayoutPage();
    }
    void LayoutPage(){
        making=true;SuspendLayout();HideFootnote();ClearPage();Theme();
        try{
            int h=quiet?46:75;
            if(quiet){
                var exit=ButtonAt("\uE73F",18,6,40,()=>SetQuiet(false),false,36);
                exit.Font=FontOf("Segoe MDL2 Assets",17);
                exit.AccessibleName="Выйти из режима чтения";
                hint=LabelAt("Режим чтения включён",(W-340)/2,6,340,36,15,false,Muted);
                hint.TextAlign=ContentAlignment.MiddleCenter;
                hint.Visible=focusHint.Enabled;
            }else hint=null;
            page=Place(new PaperPanel{BackColor=Paper},0,h,W,H-h-77);
            page.Paint+=DrawPage;
            page.MouseMove+=(s,e)=>page.Cursor=layout!=null&&layout.Hit(e.Location)!=null?Cursors.Hand:Cursors.Default;
            page.MouseClick+=(s,e)=>{
                ActiveControl=null;
                var note=layout==null?null:layout.Hit(e.Location);
                if(note!=null){ShowFootnote(note);return;}
                if(footnote!=null){HideFootnote();return;}
                if(e.X<page.Width*0.25)Turn(index-1);
                else if(e.X>page.Width*0.75)Turn(index+1);
                else SetQuiet(!quiet);
            };
            if(!quiet){
                ButtonAt(preview==null?"‹  Полка":"‹  Назад",19,16,94,Close);
                LabelAt(Settings.Title(book),131,16,W-815,40,19,true);
                ButtonAt(Person.Theme==2?"Светлая":"Тёмная",W-661,16,98,()=>{SwitchTheme();LayoutPage();});
                int x=W-554;
                flag=ButtonAt("Закладка",x,16,110,ToggleBookmark);
                flag.Visible=preview==null;
                ButtonAt("Заметки",x+119,16,98,Notes).Visible=preview==null;
                if(preview!=null && flow.Blocks.Any(b=>b.Level>0))ButtonAt("Оглавление",x,16,180,Contents);
                ButtonAt("−",x+226,16,42,()=>ScaleBy(-1));
                ButtonAt("+",x+272,16,42,()=>ScaleBy(1));
                ButtonAt("Aa",x+323,16,57,()=>{using(var dialog=new Prefs(lib))if(dialog.ShowDialog(this)==DialogResult.OK)LayoutPage();});
                ButtonAt(type=="pdf"?"EPUB":"•••",x+389,16,52,More);
                ButtonAt("Скрыть",x+450,16,85,()=>SetQuiet(true));
            }
            ButtonAt("‹",22,H-57,53,()=>Turn(index-1));
            if(flow.Blocks.Any(b=>b.Level>0))ButtonAt("Главы",W-324,H-57,95,Contents);
            ButtonAt("›",W-75,H-57,53,()=>Turn(index+1));
            count=LabelAt("",W-209,H-57,126,40,14,false,Muted);
            number=Field("",95,H-51,74);
            number.KeyDown+=(s,e)=>{if(e.KeyCode==Keys.Return){int n;if(Int32.TryParse(number.Text,out n)){Turn(n-1);ActiveControl=null;}e.SuppressKeyPress=true;}};
            rail=Place(new TrackBar{Minimum=0,Maximum=0,TickStyle=TickStyle.None,AutoSize=false,BackColor=Paper,TabStop=false},188,H-50,W-(flow.Blocks.Any(b=>b.Level>0)?530:420),35);
            rail.Scroll+=(s,e)=>{if(rail.Value!=index)Turn(rail.Value);};
            if(text.Length>0)Paginate();
            rail.Maximum=Math.Max(0,total-1);
            Turn(PageOf(current.Position));ActiveControl=null;
        }finally{making=false;ResumeLayout();Invalidate();}
    }
    void Paginate(){
        if(readingFont!=null)readingFont.Dispose();readingFont=FontOf(Person.Face,Person.Size);
        int width=Person.Margin==0?Math.Min(808,page.Width-172):
            Math.Min(page.Width,1120)*(100-2*Math.Max(4,Math.Min(22,Person.Margin)))/100;
        area=new Rectangle((page.Width-width)/2,26,width,page.Height-49);
        starts.Clear();
        int offset=0;
        using(var g=page.CreateGraphics()){
            if(layout!=null){layout.Dispose();layout=null;}
            if(flow.Blocks.Count>0||Person.Gap>0){
                var source=flow;
                if(source.Blocks.Count==0){
                    source=new FlowBook();
                    source.Blocks.Add(new FlowBook.Block{Length=text.Length});
                }
                layout=new FlowLayout(source,text,area,readingFont,style,Math.Max(0,Math.Min(16,Person.Gap)));
                layout.Measure(g,starts);
                total=starts.Count;return;
            }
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
    void Save(){current.Position=Position;current.Total=text.Length>0?text.Length:total;current.Last=DateTime.UtcNow;if(preview==null)lib.Save();}
    void Turn(int n){
        if(!ready||total<1)return;
        HideFootnote();if(layout!=null)layout.Targets.Clear();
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
        if(layout!=null)layout.Paint(g,index,Ink,Person.Theme==2?C("FFA087"):C("A31A45"));
        else if(starts.Count>index){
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
            g.InterpolationMode=InterpolationMode.HighQualityBicubic;
            if(Person.Theme==2&&pdf!=null&&invertPdf){
                using(var attributes=new System.Drawing.Imaging.ImageAttributes()){
                    var color=new System.Drawing.Imaging.ColorMatrix();
                    color.Matrix00=color.Matrix11=color.Matrix22=-0.80f;
                    color.Matrix40=color.Matrix41=color.Matrix42=0.94f;
                    attributes.SetColorMatrix(color);
                    g.DrawImage(image,new Rectangle(x,y,w,h),0,0,image.Width,image.Height,GraphicsUnit.Pixel,attributes);
                }
            }else g.DrawImage(image,x,y,w,h);
        }
    }
    void HideFootnote(){
        if(footnote!=null){footnote.Dispose();footnote=null;}
    }
    void ShowFootnote(string value){
        HideFootnote();
        int width=area.Width;
        var font=FontOf(Person.Face,Math.Max(17,Math.Min(24,Person.Size-2)));
        int lines;
        using(var g=page.CreateGraphics())lines=(int)Math.Ceiling(g.MeasureString(value,font,width-66).Height)+9;
        int height=Math.Min(Math.Min(245,page.Height/2),Math.Max(97,lines+65));
        footnote=new Panel{BackColor=Side,Bounds=new Rectangle(area.Left,page.Height-height-5,width,height)};
        page.Controls.Add(footnote);
        var title=LabelAt("СНОСКА",19,8,width-130,34,13,false,Accent);
        title.Parent=footnote;
        var close=ButtonAt("Закрыть",width-106,7,93,HideFootnote,false,34);
        close.Parent=footnote;
        var scroll=new Panel{AutoScroll=true,BackColor=Side,Bounds=new Rectangle(19,49,width-34,height-57)};
        var content=new Label{Text=value,Font=font,UseCompatibleTextRendering=true,UseMnemonic=false,BackColor=Side,ForeColor=Ink,
            Bounds=new Rectangle(0,0,width-62,lines)};
        scroll.Controls.Add(content);footnote.Controls.Add(scroll);
        footnote.Paint+=(s,e)=>Line(e.Graphics,Accent,0,0,width-1,0);
        footnote.BringToFront();scroll.Focus();
    }
    void Contents(){
        var headings=flow.Blocks.Where(b=>b.Level>0).ToArray();
        if(headings.Length==0)return;
        using(var form=new Form{Text="Оглавление",ClientSize=new Size(570,450),StartPosition=FormStartPosition.CenterParent,
            BackColor=Paper,MinimizeBox=false,MaximizeBox=false,FormBorderStyle=FormBorderStyle.FixedDialog}){
            var list=new ListBox{BackColor=Paper,ForeColor=Ink,BorderStyle=BorderStyle.None,HorizontalScrollbar=true,Font=FontOf("Georgia",18),Bounds=new Rectangle(20,22,530,350)};
            foreach(var h in headings)list.Items.Add((h.Level==2?"      ":"")+text.Substring(h.Start,h.Length));
            list.SelectedIndex=Math.Max(0,Array.FindLastIndex(headings,h=>h.Start<=Position));
            var go=new Button{Text="Перейти",Bounds=new Rectangle(400,388,148,42),BackColor=Ink,ForeColor=Paper,FlatStyle=FlatStyle.Flat,DialogResult=DialogResult.OK};
            list.DoubleClick+=(s,e)=>form.DialogResult=DialogResult.OK;
            form.Controls.AddRange(new Control[]{list,go});form.AcceptButton=go;
            if(form.ShowDialog(this)==DialogResult.OK&&list.SelectedIndex>=0)Turn(PageOf(headings[list.SelectedIndex].Start));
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
        var menu=new ContextMenuStrip{BackColor=Paper,ForeColor=Ink};
        if(text.Length>0)menu.Items.Add("Найти в книге    Ctrl+F",null,(s,e)=>FindText());
        if(type=="pdf"&&Person.Theme==2)menu.Items.Add(invertPdf?"Показать PDF в исходных цветах":"Затемнить PDF",null,(s,e)=>{invertPdf=!invertPdf;page.Invalidate();});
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
            var field=new TextBox{ForeColor=Ink,BackColor=White,Left=24,Top=34,Width=301,Font=Font,Text=term};
            var button=new Button{ForeColor=Ink,BackColor=Side,Text="Найти далее",Left=338,Top=29,Width=124,Height=37,DialogResult=DialogResult.OK};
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
