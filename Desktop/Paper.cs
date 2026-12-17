using System;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using System.Linq;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.Windows.Forms;
using System.Runtime.InteropServices;

namespace InkMind {
public class Sheet:Form {
    protected Library lib;
    public Preferences Settings{get{return lib.Settings;}}
    protected Profile Person{get{return Settings.People[Settings.Who];}}
    protected Color Paper,Side,Ink,Muted,Accent,Rule,White;
    protected int W{get{return ClientSize.Width;}}
    protected int H{get{return ClientSize.Height;}}
    // GDI+ needs the private collection to stay alive for all drawing and measurement.
    static class OpenDyslexic {
        static readonly PrivateFontCollection fonts=new PrivateFontCollection();
        public static readonly FontFamily Family;
        static OpenDyslexic(){
            foreach(var style in new[]{"Regular","Bold","Italic","BoldItalic"}){
                string path=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"lib","OpenDyslexic-"+style+".otf");
                if(!File.Exists(path))return;
                try {fonts.AddFontFile(path);}
                catch(ArgumentException){return;}
                catch(IOException){return;}
            }
            Family=fonts.Families.FirstOrDefault();
        }
    }
    public static Font FontOf(string name,int size,bool bold=false){
        var style=bold?FontStyle.Bold:FontStyle.Regular;
        if(name=="OpenDyslexic"){
            if(OpenDyslexic.Family!=null)return new Font(OpenDyslexic.Family,size,style,GraphicsUnit.Pixel);
            name="Verdana";
        }
        return new Font(name,size,style,GraphicsUnit.Pixel);
    }
    public static Color C(string code){return ColorTranslator.FromHtml("#"+code);}
    [DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(IntPtr handle,int attribute,ref int value,int size);
    void FrameTheme(){
        int value=Person.Theme==2?1:0;
        if(IsHandleCreated)DwmSetWindowAttribute(Handle,20,ref value,sizeof(int));
    }
    protected void SwitchTheme(){
        if(Person.Theme==2)Person.Theme=Person.DayTheme==1?1:0;
        else {Person.DayTheme=Person.Theme;Person.Theme=2;}
        lib.Save();
    }
    protected void Theme(){
        bool night=Person.Theme==2,warm=Person.Theme==1;
        Paper=C(night?"242525":warm?"F5E9CE":"FAF8F2");
        Side=C(night?"1C1D1D":warm?"EDE0C3":"F0EDE4");
        Ink=C(night?"F0EADC":"2B2925");
        Muted=C(night?"BAB5AB":"726F66");
        Rule=C(night?"444543":warm?"DECEAE":"DFDBCF");
        Accent=C(night?"E1A3A6":"762D3B");
        White=C(night?"323432":warm?"FAF0D8":"FFFDF8");
        BackColor=Paper;ForeColor=Ink;
        FrameTheme();
    }
    public Sheet(Library library,string title,int w,int h){
        lib=library;Text=title;Font=FontOf("Segoe UI",15);StartPosition=FormStartPosition.CenterParent;
        AutoScaleMode=AutoScaleMode.None;DoubleBuffered=true;KeyPreview=true;
        Icon=Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        ClientSize=new Size(w,h);Theme();HandleCreated+=(s,e)=>FrameTheme();
    }
    protected T Place<T>(T c,int x,int y,int w,int h) where T:Control{
        c.Bounds=new Rectangle(x,y,w,h);Controls.Add(c);return c;
    }
    protected Label LabelAt(string text,int x,int y,int w,int h,int font=15,bool serif=false,Color? color=null){
        return Place(new Label{Text=text,UseMnemonic=false,BackColor=Color.Transparent,ForeColor=color??Ink,Font=FontOf(serif?"Georgia":"Segoe UI",font),TextAlign=ContentAlignment.MiddleLeft,AutoEllipsis=true},x,y,w,h);
    }
    protected Button ButtonAt(string text,int x,int y,int w,Action action,bool strong=false,int height=40){
        var b=new Button{Text=text,UseMnemonic=false,TextAlign=ContentAlignment.MiddleCenter,Cursor=Cursors.Hand,
            FlatStyle=FlatStyle.Flat,BackColor=strong?Ink:Side,ForeColor=strong?Paper:Ink,Font=FontOf("Segoe UI",14,strong)};
        b.FlatAppearance.BorderSize=0;
        b.FlatAppearance.MouseOverBackColor=strong?(Person.Theme==2?Muted:Accent):Rule;
        b.Click+=(s,e)=>{try{action();}catch(Exception ex){Error(ex);}};
        return Place(b,x,y,w,height);
    }
    protected TextBox Field(string text,int x,int y,int w,int height=32){
        return Place(new TextBox{Text=text,BorderStyle=BorderStyle.FixedSingle,ForeColor=Ink,BackColor=White,Font=FontOf("Segoe UI",16)},x,y,w,height);
    }
    protected ComboBox SelectAt(string[] items,int selected,int x,int y,int w){
        var box=new ComboBox{DropDownStyle=ComboBoxStyle.DropDownList,FlatStyle=FlatStyle.Flat,BackColor=White,ForeColor=Ink,Font=FontOf("Segoe UI",15)};
        box.DrawMode=DrawMode.OwnerDrawFixed;box.ItemHeight=22;
        box.DrawItem+=(s,e)=>{
            if(e.Index<0)return;
            bool highlight=(e.State&DrawItemState.Selected)!=0 && (e.State&DrawItemState.ComboBoxEdit)==0;
            using(var bg=new SolidBrush(highlight?Ink:White))e.Graphics.FillRectangle(bg,e.Bounds);
            TextRenderer.DrawText(e.Graphics,box.Items[e.Index].ToString(),box.Font,e.Bounds,highlight?Paper:Ink,
                TextFormatFlags.VerticalCenter|TextFormatFlags.EndEllipsis|TextFormatFlags.NoPrefix|TextFormatFlags.SingleLine);
        };
        box.Items.AddRange(items);if(selected>=0&&selected<items.Length)box.SelectedIndex=selected;
        return Place(box,x,y,w,30);
    }
    protected void Error(Exception e){MessageBox.Show(this,e.GetBaseException().Message,"InkMind",MessageBoxButtons.OK,MessageBoxIcon.Information);}
    protected void ClearPage(){while(Controls.Count>0)Controls[0].Dispose();}
    protected static void Line(Graphics g,Color c,int x,int y,int x2,int y2){using(var p=new Pen(c))g.DrawLine(p,x,y,x2,y2);}
    protected static void Box(Graphics g,Color c,int x,int y,int w,int h){using(var b=new SolidBrush(c))g.FillRectangle(b,x,y,w,h);}
    protected static void Draw(Graphics g,string value,string font,int size,Color c,int x,int y,int w,int h,bool bold=false,bool center=false){
        using(var f=FontOf(font,size,bold))
        using(var b=new SolidBrush(c))
        using(var format=new StringFormat{Trimming=StringTrimming.EllipsisCharacter,Alignment=center?StringAlignment.Center:StringAlignment.Near,FormatFlags=StringFormatFlags.LineLimit}){
            g.DrawString(value,f,b,new RectangleF(x,y,w,h),format);
        }
    }
    protected void AsDialog(){FormBorderStyle=FormBorderStyle.FixedDialog;MaximizeBox=false;MinimizeBox=false;}
}
public class PaperPanel:Panel {
    public PaperPanel(){DoubleBuffered=true;ResizeRedraw=true;}
}
public sealed class CardInfo:Sheet {
    public CardInfo(Library lib,Item item):base(lib,"О книге",480,418){
        AsDialog();
        LabelAt("Карточка книги",28,16,400,48,27,true);
        LabelAt("Название",30,85,110,30);
        var title=Field(Settings.Title(item),139,88,310);
        LabelAt("Автор",30,135,110,30);
        var author=Field(Settings.Author(item),139,138,310);
        LabelAt("Подборка",30,185,110,30);
        var folder=Field(Settings.Folder(item),139,188,310);
        LabelAt("Подборки и названия видны на ПК. Название самого файла и его содержимое останутся прежними.",30,228,414,62,14,false,Muted);
        LabelAt(item.name,30,287,414,30,13,false,Muted);
        ButtonAt("Отмена",30,345,116,Close);
        ButtonAt("Сохранить",298,345,150,()=>{
            if(String.IsNullOrWhiteSpace(title.Text))return;
            Settings.Titles[item.hash]=title.Text.Trim();Settings.Authors[item.hash]=author.Text.Trim();Settings.Folders[item.hash]=folder.Text.Trim();
            lib.Save();DialogResult=DialogResult.OK;Close();
        },true);
    }
}
public sealed class Prefs:Sheet {
    readonly ComboBox theme,font,picker;
    readonly NumericUpDown size,margin,gap;
    readonly PaperPanel sample;
    readonly Button remove;
    readonly TextBox name;
    readonly PagePreset[] books;
    readonly System.Collections.Generic.List<PagePreset> custom;
    bool updating;
    static PagePreset Edition(string name,string face,int size,double ratio,int margin){
        using(var f=FontOf(face,size)){
            int gap=Math.Max(0,(int)Math.Round(size*ratio-f.GetHeight(96)));
            return new PagePreset{Name=name,Face=face,Size=size,Gap=gap,Margin=margin};
        }
    }
    NumericUpDown Step(int value,int lo,int hi,int x,int y){
        return Place(new NumericUpDown{Minimum=lo,Maximum=hi,BackColor=White,ForeColor=Ink,Value=Math.Max(lo,Math.Min(hi,value))},x,y,80,30);
    }
    public Prefs(Library library):base(library,"Читатели и оформление",842,562){
        AsDialog();
        books=new[]{
            Edition("Карманное издание","Times New Roman",18,1.20,7),
            Edition("Классический роман","Georgia",22,14.0/11,11),
            Edition("Современная проза","Cambria",24,16.0/12,12),
            Edition("Научное издание","Times New Roman",20,1.20,13),
            Edition("Крупная печать","Palatino Linotype",28,1.43,14),
            new PagePreset{Name="OpenDyslexic",Face="OpenDyslexic",Size=21,Margin=10,Gap=4}
        };
        custom=(Person.Presets??new System.Collections.Generic.List<PagePreset>()).ToList();
        LabelAt("Читатели и оформление",29,11,454,48,26,true);
        LabelAt("Имя первого",31,74,128,28);
        var a=Field(Settings.People[0].Name,164,76,220);
        LabelAt("Имя второго",31,115,128,28);
        var b=Field(Settings.People[1].Name,164,117,220);
        LabelAt("Страница · "+Person.Name,30,166,355,39,20,true);
        LabelAt("Бумага",31,216,118,28);
        theme=SelectAt(new[]{"Молочная","Сепия","Тёмная"},Person.Theme,164,217,220);
        LabelAt("Шрифт",31,259,118,28);
        var fonts=new[]{"Georgia","Palatino Linotype","Cambria","Times New Roman","Segoe UI","Verdana","OpenDyslexic"};
        font=SelectAt(fonts,Math.Max(0,Array.IndexOf(fonts,Person.Face)),164,260,220);
        LabelAt("Размер",31,301,126,28);
        size=Step(Person.Size,15,40,164,302);
        LabelAt("Интервал +",31,343,126,28);
        gap=Step(Person.Gap,0,16,164,344);
        LabelAt("пикселей",255,342,127,28,14,false,Muted);
        LabelAt("Поля, %",31,385,126,28);
        margin=Step(Person.Margin,0,22,164,386);
        LabelAt("0 — авто",255,384,127,28,14,false,Muted);
        LabelAt("У каждого читателя свои пресеты, прогресс, закладки и заметки.",31,422,355,56,14,false,Muted);
        LabelAt("Пресеты",419,17,387,38,21,true);
        picker=SelectAt(new[]{"Свои настройки"},0,422,73,276);
        remove=ButtonAt("Удалить",707,71,103,RemovePreset,false,34);
        name=Field("",422,117,211);name.MaxLength=48;name.AccessibleName="Название пресета";
        ButtonAt("Сохранить пресет",644,113,166,SavePreset,false,36);
        LabelAt("Введите название слева и сохраните пресет.",422,153,391,29,13,false,Muted);
        sample=Place(new PaperPanel(),422,193,388,274);
        sample.Paint+=DrawSample;
        theme.SelectedIndexChanged+=Changed;font.SelectedIndexChanged+=Changed;
        size.ValueChanged+=Changed;gap.ValueChanged+=Changed;margin.ValueChanged+=Changed;
        picker.SelectedIndexChanged+=(s,e)=>ApplyPreset();
        Reload();
        ButtonAt("Отмена",31,493,117,Close);
        ButtonAt("Сохранить",651,493,159,()=>{
            if(String.IsNullOrWhiteSpace(a.Text)||String.IsNullOrWhiteSpace(b.Text))return;
            Settings.People[0].Name=a.Text.Trim();Settings.People[1].Name=b.Text.Trim();
            if(Person.Theme!=2)Person.DayTheme=Person.Theme;
            Person.Theme=theme.SelectedIndex;Person.Face=font.Text;Person.Size=(int)size.Value;
            Person.Margin=(int)margin.Value;Person.Gap=(int)gap.Value;Person.Presets=custom;
            lib.Save();DialogResult=DialogResult.OK;Close();
        },true);
    }
    PagePreset Current(){
        return new PagePreset{Name=name.Text.Trim(),Face=font.Text,Size=(int)size.Value,Theme=theme.SelectedIndex,Gap=(int)gap.Value,Margin=(int)margin.Value};
    }
    void Reload(){
        updating=true;
        picker.Items.Clear();picker.Items.Add("Свои настройки");
        foreach(var entry in custom.Concat(books))picker.Items.Add(entry.Name);
        var current=Current();
        picker.SelectedIndex=1+Array.FindIndex(custom.Concat(books).ToArray(),p=>p.Matches(current));
        updating=false;UpdateSelection();
    }
    void UpdateSelection(){
        remove.Enabled=picker.SelectedIndex>0&&picker.SelectedIndex<=custom.Count;
        sample.Invalidate();
    }
    void Changed(object sender,EventArgs args){
        if(updating)return;
        picker.SelectedIndex=0;
        UpdateSelection();
    }
    void ApplyPreset(){
        if(updating)return;
        int n=picker.SelectedIndex-1;
        if(n>=0){
            var value=n<custom.Count?custom[n]:books[n-custom.Count];
            updating=true;
            font.SelectedIndex=font.Items.IndexOf(value.Face);size.Value=value.Size;
            gap.Value=value.Gap;margin.Value=value.Margin;
            if(value.Theme>=0)theme.SelectedIndex=value.Theme;
            updating=false;
        }
        UpdateSelection();
    }
    void SavePreset(){
        var value=Current();
        if(value.Name.Length==0){name.Focus();return;}
        Func<PagePreset,bool> same=p=>String.Equals(p.Name,value.Name,StringComparison.CurrentCultureIgnoreCase);
        if(books.Any(same)||value.Name=="Свои настройки"){
            MessageBox.Show(this,"Выберите другое имя для своего пресета.");return;
        }
        var existing=custom.FirstOrDefault(same);
        if(existing!=null){
            if(MessageBox.Show(this,"Заменить пресет «"+existing.Name+"»?","InkMind",MessageBoxButtons.YesNo)!=DialogResult.Yes)return;
            custom.Remove(existing);
        }
        custom.Insert(0,value);name.Clear();Reload();
    }
    void RemovePreset(){
        if(!remove.Enabled)return;
        custom.RemoveAt(picker.SelectedIndex-1);Reload();
    }
    void DrawSample(object sender,PaintEventArgs e){
        var p=Current();
        var g=e.Graphics;
        g.Clear(C(p.Theme==2?"242525":p.Theme==1?"F5E9CE":"FAF8F2"));
        int inset=(p.Margin==0?11:p.Margin)*sample.Width/100;
        var inner=new Rectangle(inset,20,sample.Width-inset*2,sample.Height-38);
        string text="На рассвете море отступило так далеко, что из воды показалась старая мостовая. Между камнями поблёскивали лужицы. В одной из них лежала медная астролябия. За дюнами показался парус.";
        var book=new FlowBook();
        book.Blocks.Add(new FlowBook.Block{Length=text.Length});
        using(var f=FontOf(p.Face,p.Size))
        using(var format=new StringFormat(StringFormat.GenericTypographic){FormatFlags=StringFormatFlags.LineLimit|StringFormatFlags.MeasureTrailingSpaces})
        using(var preview=new FlowLayout(book,text,inner,f,format,p.Gap)){
            preview.Measure(g,new System.Collections.Generic.List<int>());
            preview.Paint(g,0,C(p.Theme==2?"F0EADC":"2B2925"),Accent);
        }
        using(var border=new Pen(Rule))g.DrawRectangle(border,0,0,sample.Width-1,sample.Height-1);
    }
}
public sealed class AccessDialog:Sheet {
    public AccessDialog(Library lib,Approval request):base(lib,"InkMind   ·   Новый iPad",474,326){
        AsDialog();
        LabelAt("Разрешить доступ к полке?",28,16,430,45,26,true);
        LabelAt("Сравните число на этом экране и на iPad.",30,65,412,25,15,false,Muted);
        var digits=LabelAt(string.Join(" ",request.Digits.ToCharArray()),30,106,414,66,34,false,Accent);
        digits.TextAlign=ContentAlignment.MiddleCenter;
        digits.Font=FontOf("Consolas",35,true);digits.BackColor=Side;
        LabelAt("Устройство "+request.Peer+" сможет скачивать все книги и добавлять свои. Если вы не подключали iPad или цифры отличаются, отклоните запрос.",30,179,414,77,14,false,Muted);
        var reject=ButtonAt("Отклонить",30,263,150,()=>{request.Decide(false);Close();});
        ButtonAt("Цифры совпали · Разрешить",192,263,252,()=>{request.Decide(true);Close();},true);
        ActiveControl=reject;CancelButton=reject;
        var clock=new System.Windows.Forms.Timer{Interval=250};
        clock.Tick+=(s,e)=>{if(!request.Active)Close();};
        Shown+=(s,e)=>clock.Start();
        FormClosing+=(s,e)=>request.Decide(false);
        Disposed+=(s,e)=>{clock.Dispose();request.Decide(false);};
    }
}
public sealed class PairDialog:Sheet {
    readonly HomeServer server;
    ComboBox adapters;
    CheckBox remember;
    Button toggle;
    Label state,details;
    Address Selected {get{return adapters.SelectedItem as Address;}}
    void Changed(){
        bool trusted=Selected!=null&&Selected.Network!="";
        remember.Enabled=trusted&&!server.Running;
        remember.Checked=trusted && (!server.Running||Settings.RememberNetwork==Selected.Network);
        remember.Text=trusted?"Включать обмен при запуске InkMind в этой частной сети":"Автозапуск доступен только в частной сети Windows";
    }
    void Display(){
        adapters.Enabled=!server.Running;
        toggle.Enabled=server.Running||Selected!=null;
        state.Text=server.Running?"Обмен включён   ·   "+server.ServiceName+"   ·   "+server.AddressText:"Обмен выключен";
        details.Text=server.Running?server.Status
            :Selected==null?"Подключитесь к домашней сети и откройте это окно снова."
            :Selected.Network==""?"Если это ваш домашний роутер, для автозапуска выберите в свойствах сети Windows профиль «Частная сеть»."
            :"Включайте обмен только в своей домашней сети.";
        toggle.Text=server.Running?"Остановить обмен":"Включить обмен";
    }
    void RefreshAddresses(){
        adapters.Items.Clear();
        var addresses=Address.Local();
        foreach(var a in addresses)adapters.Items.Add(a);
        adapters.SelectedItem=addresses.FirstOrDefault(a=>a.IP.ToString()==server.AddressText)
            ??addresses.FirstOrDefault(a=>a.Network!=""&&a.Network==Settings.RememberNetwork)
            ??addresses.FirstOrDefault(a=>a.IP.ToString()==Settings.Adapter)
            ??addresses.FirstOrDefault();
        Changed();Display();
    }
    public PairDialog(Library lib,HomeServer service):base(lib,"Подключить iPad",564,497){
        AsDialog();server=service;
        LabelAt("Семейная полка",30,16,500,49,30,true);
        LabelAt("Подключите iPad и ПК к одному роутеру. Компьютер может быть подключён по кабелю. Оставьте InkMind открытым.",32,70,502,54,15,false,Muted);
        adapters=Place(new ComboBox{DropDownStyle=ComboBoxStyle.DropDownList,FlatStyle=FlatStyle.Flat,BackColor=White,ForeColor=Ink},32,140,500,32);
        remember=Place(new CheckBox{ForeColor=Ink,Font=FontOf("Segoe UI",14)},32,176,500,30);
        adapters.SelectedIndexChanged+=(s,e)=>{Changed();Display();};
        state=LabelAt("",32,218,500,30,19,true,Accent);
        details=LabelAt("",32,249,500,40,14,false,Muted);
        toggle=ButtonAt("",32,301,228,()=>{
            if(server.Running){server.Stop();Settings.RememberNetwork="";}
            else{
                var a=Selected;
                if(a==null)return;
                var current=Address.Local().FirstOrDefault(n=>n.IP.Equals(a.IP)&&n.Index==a.Index&&n.Profile==a.Profile);
                if(current==null){RefreshAddresses();throw new InvalidOperationException("Сеть изменилась. Выберите её ещё раз.");}
                server.Start(current);Settings.Adapter=current.IP.ToString();
                Settings.RememberNetwork=remember.Checked?current.Network:"";
            }
            Changed();Display();lib.Save();
        },true);
        ButtonAt("Сбросить доступ",272,301,171,()=>{
            if(MessageBox.Show(this,"Отключить все iPad? Для новой связи нужно будет снова сравнить цифры.","Сброс доступа",MessageBoxButtons.YesNo,MessageBoxIcon.Question,MessageBoxDefaultButton.Button2)==DialogResult.Yes){
                server.Rotate();Settings.RememberNetwork="";RefreshAddresses();lib.Save();
            }
        });
        LabelAt("На полке iPad нажмите «Синхронизировать». В первый раз сверьте цифры и подтвердите доступ на обоих устройствах. Личные заметки и прогресс чтения останутся у каждого свои.",32,355,500,77,15,false,Muted);
        ButtonAt("Готово",400,437,132,Close,true);
        RefreshAddresses();
        Activated+=(s,e)=>{
            var a=Selected;
            if(!server.Running && (a==null||!Address.Local().Any(n=>n.IP.Equals(a.IP)&&n.Index==a.Index&&n.Profile==a.Profile)))RefreshAddresses();
        };
        var clock=new System.Windows.Forms.Timer{Interval=450};
        clock.Tick+=(s,e)=>{
            if(adapters.Enabled==server.Running || (server.Running && (Selected==null||Selected.IP.ToString()!=server.AddressText)))RefreshAddresses();
            else Display();
        };
        Shown+=(s,e)=>clock.Start();
        Disposed+=(s,e)=>clock.Dispose();
    }
}
public sealed class ConvertDialog:Sheet {
    Reflow.Preview source;
    readonly CancellationTokenSource stop=new CancellationTokenSource();
    readonly Item original;
    RichTextBox body;
    TextBox title;
    Reflow.Options renderedStyle;
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr window,int message,IntPtr wparam,IntPtr lparam);
    void PausePaint(bool pause){
        SendMessage(body.Handle,0x000B,pause?IntPtr.Zero:new IntPtr(1),IntPtr.Zero);
        if(!pause)body.Invalidate();
    }
    void ShowEmphasis(){
        bool[] map=renderedStyle.Italic;
        if(map==null)return;
        using(var face=new Font(body.Font,FontStyle.Italic)){
            for(int i=0;i<map.Length;){
                if(!map[i]){i++;continue;}
                int first=i;
                while(i<map.Length&&map[i])i++;
                body.Select(first,i-first);
                body.SelectionFont=face;
            }
        }
        body.Select(0,0);body.ScrollToCaret();
    }
    [DllImport("user32.dll",EntryPoint="SendMessageW",ExactSpelling=true)]
    static extern IntPtr GetFormat(IntPtr window,int message,IntPtr selection,[In,Out] byte[] format);
    void ReadEmphasis(bool[] map,int start,int length){
        if(length<=0)return;
        body.Select(start,length);
        // RichTextBox.SelectionFont can return a regular font for a mixed range.
        // EM_GETCHARFORMAT returns a bit mask of properties shared by the selection.
        const int EM_GETCHARFORMAT=0x043A,CFM_ITALIC=2;
        var format=new byte[92]; // CHARFORMATW
        format[0]=(byte)format.Length;
        GetFormat(body.Handle,EM_GETCHARFORMAT,new IntPtr(1),format);
        if((format[4]&CFM_ITALIC)!=0 || length==1){
            if((format[8]&CFM_ITALIC)!=0)for(int i=start;i<start+length;i++)map[i]=true;
            return;
        }
        int half=length/2;
        ReadEmphasis(map,start,half);ReadEmphasis(map,start+half,length-half);
    }
    void ToggleItalic(){
        if(source==null||body.ReadOnly||body.SelectionLength==0)return;
        using(var old=body.SelectionFont)
        using(var face=new Font(body.Font,old!=null&&old.Italic?FontStyle.Regular:FontStyle.Italic)){
            body.SelectionFont=face;
        }
        body.Modified=true;body.Focus();
    }
    CheckBox headers,hyphens,columns,lines,chapters,center,numbers;
    ComboBox notes;
    Label state;
    Button save,preview;
    bool dirty,rendering;
    string renderedOptions,diagnostics;
    string FormatKey(){return string.Join("/",headers.Checked,hyphens.Checked,columns.Checked,lines.Checked,chapters.Checked,numbers.Checked,notes.SelectedIndex);}
    CheckBox Check(string text,int x,int y,int w,bool value){
        return Place(new CheckBox{Checked=value,Text=text,FlatStyle=FlatStyle.Flat,Font=FontOf("Segoe UI",14)},x,y,w,28);
    }
    public ConvertDialog(Library library,Item item):base(library,"PDF → EPUB",920,Math.Min(855,Screen.PrimaryScreen.WorkingArea.Height-76)){
        AsDialog();original=item;
        var opt=Settings.Conversion??new Reflow.Options();
        LabelAt("Из PDF в электронную книгу",27,11,636,47,27,true);
        title=Field(Settings.Title(item),31,66,858);
        headers=Check("Убрать колонтитулы",31,105,182,true);
        hyphens=Check("Склеить переносы",222,105,175,true);
        columns=Check("Две колонки",404,105,145,false);
        lines=Check("Все строки исходника",571,105,239,false);
        chapters=Check("Главы и подглавы",31,138,182,opt.Chapters);
        center=Check("По центру",222,138,151,opt.Center);
        numbers=Check("Нумеровать заголовки без номера",404,138,445,opt.Number);
        LabelAt("Сноски",31,177,74,31,15,true);
        notes=SelectAt(new[]{"Открывать внизу по нажатию","Перенести в конец книги","Оставить как в PDF"},Math.Max(0,Math.Min(2,opt.NoteMode)),108,180,302);
        ButtonAt("Собрать заново",715,174,174,()=>Ensure(true),false,36);
        ButtonAt("Глава",31,222,92,()=>Mark("# "),false,32);
        ButtonAt("Подглава",131,222,111,()=>Mark("## "),false,32);
        ButtonAt("Абзац",250,222,89,()=>Mark(""),false,32);
        ButtonAt("Курсив",348,222,102,ToggleItalic,false,32);
        LabelAt("Выделите фразу и нажмите «Курсив» или Ctrl+I.",468,220,422,36,14,false,Muted);
        body=Place(new RichTextBox{Multiline=true,MaxLength=10000000,DetectUrls=false,ScrollBars=RichTextBoxScrollBars.Vertical,
            BackColor=White,ForeColor=Ink,BorderStyle=BorderStyle.FixedSingle,Font=FontOf("Georgia",18),ReadOnly=true},31,264,858,H-404);
        state=LabelAt("Читаю PDF…",31,H-136,858,53,14,false,Muted);
        LabelAt("В редакторе [^3.1] означает сноску 1 со страницы 3. В книге у слова останется только цифра.",31,H-83,470,68,13,false,Muted);
        preview=ButtonAt("Как в книге",524,H-68,159,()=>Export(true),false,44);
        save=ButtonAt("Сохранить EPUB",695,H-68,194,()=>Export(false),true,44);
        save.Enabled=preview.Enabled=false;
        body.KeyDown+=(s,e)=>{if(e.KeyData==(Keys.Control|Keys.I)){e.SuppressKeyPress=true;ToggleItalic();}};
        body.TextChanged+=(s,e)=>{if(!rendering)save.Enabled=preview.Enabled=source!=null&&body.TextLength>0;};
        foreach(var c in new[]{headers,hyphens,columns,lines,chapters,numbers})c.CheckedChanged+=(s,e)=>Change();
        notes.SelectedIndexChanged+=(s,e)=>Change();
        Change();
        FormClosed+=(s,e)=>stop.Cancel();Shown+=LoadPreview;
    }
    void Change(){
        hyphens.Enabled=notes.Enabled=chapters.Enabled=!lines.Checked;
        center.Enabled=numbers.Enabled=!lines.Checked&&chapters.Checked;
        if(source==null)return;
        dirty=renderedOptions!=FormatKey();
        if(!dirty){state.Text=diagnostics;return;}
        if(!body.Modified)Render();
        else state.Text="Настройки изменились. «Собрать заново» заменит ручные правки. Отмените изменения настроек или сначала скопируйте исправленный текст.";
    }
    Reflow.Options Options(){
        return new Reflow.Options{Chapters=chapters.Checked,Center=center.Checked,Number=numbers.Checked,NoteMode=notes.SelectedIndex};
    }
    bool Ensure(bool force){
        if(source==null)return false;
        if(!force&&!dirty)return true;
        if(body.Modified&&MessageBox.Show(this,"Заменить ручные правки новым текстом из PDF?","Предпросмотр",MessageBoxButtons.YesNo,
            MessageBoxIcon.Question,MessageBoxDefaultButton.Button2)!=DialogResult.Yes)return false;
        Render();return true;
    }
    void Mark(string prefix){
        if(source==null || body.ReadOnly || !Ensure(false))return;
        string s=body.Text;
        int from=s.LastIndexOf('\n',Math.Max(0,body.SelectionStart-1))+1;
        int end=s.IndexOf('\n',from);if(end<0)end=s.Length;
        string value=s.Substring(from,end-from).Trim();
        if(value.Length==0||value.StartsWith("[^"))return;
        int skip=value.StartsWith("## ")?3:value.StartsWith("# ")?2:0;
        body.Select(from,s.Substring(from,end-from).Length-s.Substring(from,end-from).TrimStart().Length+skip);
        body.SelectedText=prefix;body.Modified=true;body.Focus();
    }
    void Export(bool sample){
        if(!Ensure(false)||String.IsNullOrWhiteSpace(title.Text))return;
        string dest=Path.Combine(lib.Root,Guid.NewGuid().ToString("N")+".epub");
        try{
            var options=Options();
            string edited=body.Text;
            options.Formatted=edited;
            if(!body.Modified && renderedStyle!=null && renderedStyle.Formatted==edited){
                options.Italic=renderedStyle.Italic;
            }else{
                int start=body.SelectionStart,length=body.SelectionLength;
                PausePaint(true);
                try{
                    options.Italic=new bool[edited.Length];
                    ReadEmphasis(options.Italic,0,edited.Length);
                }finally{body.Select(start,length);PausePaint(false);}
            }
            Reflow.Write(dest,title.Text,edited,options);
            options.Formatted=null;options.Italic=null;
            string name=String.Join(" ",title.Text.Split(Path.GetInvalidFileNameChars(),StringSplitOptions.RemoveEmptyEntries)).Trim().Trim('.');
            if(name.Length>78)name=name.Substring(0,78);
            if(sample){
                var item=new Item{name=name+".epub",hash=Guid.NewGuid().ToString("N")};
                using(var dialog=new Reading(lib,item,dest))dialog.ShowDialog(this);
                return;
            }
            using(var input=File.OpenRead(dest))lib.Store(name+".epub",input.Length,null,input);
            Settings.Conversion=options;lib.Save();DialogResult=DialogResult.OK;Close();
        }finally{if(File.Exists(dest))File.Delete(dest);}
    }
    void Render(){
        rendering=true;
        try{
            body.ReadOnly=false;
            renderedStyle=Options();
            Reflow.Flow(source,headers.Checked,hyphens.Checked,columns.Checked,lines.Checked,true,renderedStyle);
            PausePaint(true);
            try{
                body.Clear();body.SelectionFont=body.Font;
                body.Text=renderedStyle.Formatted;
                ShowEmphasis();
            }finally{PausePaint(false);}
            body.Modified=false;body.ClearUndo();dirty=false;renderedOptions=FormatKey();
            state.Text=diagnostics="Страниц — "+source.Pages.Count+"     Глав — "+source.Chapters+"     Подглав — "+source.Subchapters+
                "     Сносок — "+source.Notes+"     По нажатию — "+source.Linked+
                (notes.SelectedIndex==0&&source.Notes>source.Linked?"     В конце — "+(source.Notes-source.Linked):"")+
                "\r\nРаспознано сканов — "+source.Scans+"     Без текста — "+source.Empty+"     Убрано колонтитулов и номеров — "+source.Removed+"     Склеено переносов — "+source.Joined;
            save.Enabled=preview.Enabled=body.TextLength>0;
        }finally{rendering=false;}
    }
    async void LoadPreview(object sender,EventArgs e){
        try{
            var progress=new Progress<string>(s=>{if(!IsDisposed&&source==null)state.Text=s;});
            source=await Task.Run(()=>Reflow.Read(lib.PathOf(original),progress,stop.Token));
            if(!IsDisposed)Render();
        }catch(Exception ex){if(!IsDisposed)state.Text="Не удалось разобрать PDF. "+ex.GetBaseException().Message;}
    }
}
}
