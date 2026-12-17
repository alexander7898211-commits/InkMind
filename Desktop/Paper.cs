using System;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using System.Linq;
using System.Drawing;
using System.Drawing.Drawing2D;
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
    public static Font FontOf(string name,int size,bool bold=false){return new Font(name,size,bold?FontStyle.Bold:FontStyle.Regular,GraphicsUnit.Pixel);}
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
    public Prefs(Library library):base(library,"Читатели и оформление",510,522){
        AsDialog();
        LabelAt("Читатели и оформление",30,14,450,54,27,true);
        LabelAt("Имя первого",32,87,185,28);
        var a=Field(Settings.People[0].Name,219,88,256);
        LabelAt("Имя второго",32,133,185,28);
        var b=Field(Settings.People[1].Name,219,134,256);
        LabelAt("Вид для профиля «"+Person.Name+"»",30,192,450,37,19,true);
        LabelAt("Бумага",32,244,185,28);
        var theme=SelectAt(new[]{"Молочная","Сепия","Тёмная"},Person.Theme,219,246,256);
        LabelAt("Шрифт книги",32,290,185,28);
        var fonts=new[]{"Georgia","Palatino Linotype","Cambria","Times New Roman","Segoe UI","Verdana"};
        var font=SelectAt(fonts,Array.IndexOf(fonts,Person.Face),219,292,256);
        LabelAt("Размер",32,336,185,28);
        var size=Place(new NumericUpDown{Minimum=15,Maximum=40,BackColor=White,ForeColor=Ink,Value=Person.Size},219,338,95,34);
        LabelAt("У каждого свой прогресс, закладки и заметки. Профили на этом ПК переключаются без пароля.",32,372,440,54,14,false,Muted);
        ButtonAt("Отмена",32,454,115,Close);
        ButtonAt("Сохранить",317,454,157,()=>{
            if(String.IsNullOrWhiteSpace(a.Text)||String.IsNullOrWhiteSpace(b.Text))return;
            Settings.People[0].Name=a.Text.Trim();Settings.People[1].Name=b.Text.Trim();
            if(Person.Theme!=2)Person.DayTheme=Person.Theme;
            Person.Theme=theme.SelectedIndex;Person.Face=font.Text;Person.Size=(int)size.Value;lib.Save();DialogResult=DialogResult.OK;Close();
        },true);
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
    TextBox body,title;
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
        LabelAt("Поставьте курсор в строку, чтобы изменить её тип.",355,220,532,36,14,false,Muted);
        body=Place(new TextBox{Multiline=true,MaxLength=10000000,AcceptsReturn=true,ScrollBars=ScrollBars.Vertical,
            BackColor=White,ForeColor=Ink,BorderStyle=BorderStyle.FixedSingle,Font=FontOf("Georgia",18),ReadOnly=true},31,264,858,H-404);
        state=LabelAt("Читаю PDF…",31,H-136,858,53,14,false,Muted);
        LabelAt("В редакторе [^3.1] означает сноску 1 со страницы 3. В книге у слова останется только цифра.",31,H-83,470,68,13,false,Muted);
        preview=ButtonAt("Как в книге",524,H-68,159,()=>Export(true),false,44);
        save=ButtonAt("Сохранить EPUB",695,H-68,194,()=>Export(false),true,44);
        save.Enabled=preview.Enabled=false;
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
        int end=s.IndexOf('\r',from);if(end<0)end=s.Length;
        string value=s.Substring(from,end-from).Trim();
        if(value.Length==0||value.StartsWith("[^"))return;
        if(value.StartsWith("## "))value=value.Substring(3);else if(value.StartsWith("# "))value=value.Substring(2);
        body.Select(from,end-from);body.SelectedText=prefix+value;body.Modified=true;body.Focus();
    }
    void Export(bool sample){
        if(!Ensure(false)||String.IsNullOrWhiteSpace(title.Text))return;
        string dest=Path.Combine(lib.Root,Guid.NewGuid().ToString("N")+".epub");
        try{
            var options=Options();
            Reflow.Write(dest,title.Text,body.Text,options);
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
            body.Text=Reflow.Flow(source,headers.Checked,hyphens.Checked,columns.Checked,lines.Checked,true,Options());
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
