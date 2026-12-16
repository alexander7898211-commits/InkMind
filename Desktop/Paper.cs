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
    }
    public Sheet(Library library,string title,int w,int h){
        lib=library;Text=title;Font=FontOf("Segoe UI",15);StartPosition=FormStartPosition.CenterParent;
        AutoScaleMode=AutoScaleMode.None;DoubleBuffered=true;KeyPreview=true;
        Icon=Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        ClientSize=new Size(w,h);Theme();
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
        var theme=SelectAt(new[]{"Молочная","Сепия","Ночь"},Person.Theme,219,246,256);
        LabelAt("Шрифт книги",32,290,185,28);
        var fonts=new[]{"Georgia","Palatino Linotype","Cambria","Times New Roman","Segoe UI","Verdana"};
        var font=SelectAt(fonts,Array.IndexOf(fonts,Person.Face),219,292,256);
        LabelAt("Размер",32,336,185,28);
        var size=Place(new NumericUpDown{Minimum=15,Maximum=40,Value=Person.Size},219,338,95,34);
        LabelAt("У каждого свой прогресс, закладки и заметки. Профили на этом ПК переключаются без пароля.",32,372,440,54,14,false,Muted);
        ButtonAt("Отмена",32,454,115,Close);
        ButtonAt("Сохранить",317,454,157,()=>{
            if(String.IsNullOrWhiteSpace(a.Text)||String.IsNullOrWhiteSpace(b.Text))return;
            Settings.People[0].Name=a.Text.Trim();Settings.People[1].Name=b.Text.Trim();
            Person.Theme=theme.SelectedIndex;Person.Face=font.Text;Person.Size=(int)size.Value;lib.Save();DialogResult=DialogResult.OK;Close();
        },true);
    }
}
public sealed class PairDialog:Sheet {
    readonly HomeServer server;
    PictureBox image;
    ComboBox adapters;
    Button toggle;
    Label state;
    void Display(){
        if(image.Image!=null){var prior=image.Image;image.Image=null;prior.Dispose();}
        if(server.Running)image.Image=server.Picture();
        image.Visible=server.Running;adapters.Enabled=!server.Running;
        state.Text=server.Running?"Обмен включён. Сканируйте код в InkMind на iPad.":"Обмен выключен. Выберите домашнюю сеть.";
        toggle.Text=server.Running?"Остановить обмен":"Включить обмен";
    }
    public PairDialog(Library lib,HomeServer service):base(lib,"Подключить iPad",790,527){
        AsDialog();server=service;
        LabelAt("Семейная полка",30,19,600,52,30,true);
        LabelAt("Оба устройства должны быть в одной домашней сети. Оставьте InkMind открытым на ПК на время обмена.",32,79,370,75,15,false,Muted);
        adapters=Place(new ComboBox{DropDownStyle=ComboBoxStyle.DropDownList,BackColor=White,ForeColor=Ink},32,178,361,34);
        foreach(var ip in Address.Local()){
            adapters.Items.Add(ip);if(ip.IP.ToString()==Settings.Adapter)adapters.SelectedItem=ip;
        }
        if(adapters.SelectedIndex<0&&adapters.Items.Count>0)adapters.SelectedIndex=0;
        state=LabelAt("",32,218,360,56,15);
        toggle=ButtonAt("",32,287,195,()=>{
            if(server.Running)server.Stop();
            else{
                var a=adapters.SelectedItem as Address;
                if(a==null)throw new InvalidOperationException("Подключите компьютер к домашней Wi-Fi или Ethernet-сети.");
                server.Start(a.IP);Settings.Adapter=a.IP.ToString();lib.Save();
            }
            Display();
        },true);
        ButtonAt("Сбросить код",237,287,156,()=>{
            if(MessageBox.Show(this,"Отключить все iPad? Для новой связи нужно будет отсканировать новый код.","Сброс кода",MessageBoxButtons.YesNo)==DialogResult.Yes){server.Rotate();Display();}
        });
        LabelAt("В приложении на iPad откройте «Обмен» → «Общая библиотека на ПК». Разрешите локальную сеть, затем нажмите «Синхронизировать».",32,339,363,106,14,false,Muted);
        LabelAt("После включения обмена здесь появится QR-код.",448,176,279,105,19,true,Muted);
        image=Place(new PictureBox{BackColor=Color.White,SizeMode=PictureBoxSizeMode.Zoom},438,81,314,314);
        LabelAt("Код открывает доступ ко всем книгам. Держите его в секрете.",439,401,315,47,13,false,Muted);
        ButtonAt("Копировать код",32,463,175,()=>{if(server.Running){Clipboard.SetText(server.QR);state.Text="Скопировано. Удалите код из буфера после ввода."; }});
        ButtonAt("Готово",618,463,133,Close,true);
        FormClosed+=(s,e)=>{if(image.Image!=null)image.Image.Dispose();};
        Display();
    }
}

public sealed class ConvertDialog:Sheet {
    Reflow.Preview source;
    readonly CancellationTokenSource stop=new CancellationTokenSource();
    readonly Item original;
    TextBox body,title;
    CheckBox headers,hyphens,columns,lines,notes;
    Label state;
    Button save;
    CheckBox Check(string text,int x,int w,bool value){return Place(new CheckBox{Checked=value,Text=text,FlatStyle=FlatStyle.Flat,Font=FontOf("Segoe UI",14)},x,111,w,29);}
    public ConvertDialog(Library library,Item item):base(library,"PDF → EPUB",865,Math.Min(796,Screen.PrimaryScreen.WorkingArea.Height-80)){
        AsDialog();original=item;
        LabelAt("Из PDF в электронную книгу",27,11,800,48,27,true);
        title=Field(Settings.Title(item),31,71,798);
        headers=Check("Убрать колонтитулы",31,178,true);hyphens=Check("Склеить переносы",220,178,true);
        columns=Check("Две колонки",403,125,false);lines=Check("Все строки",540,117,false);
        notes=Place(new CheckBox{Checked=true,Text="Сноски в конец книги",FlatStyle=FlatStyle.Flat,Font=FontOf("Segoe UI",14)},31,143,199,26);
        LabelAt("Сохранить примечания отдельно от основного текста",236,143,589,26,13,false,Muted);
        lines.CheckedChanged+=(s,e)=>{hyphens.Enabled=!lines.Checked;notes.Enabled=!lines.Checked;};
        ButtonAt("Собрать заново",662,109,168,()=>{
            if(source!=null&&(!body.Modified||MessageBox.Show(this,"Заменить ручные правки новым текстом?","Предпросмотр",MessageBoxButtons.YesNo)==DialogResult.Yes))Render();
        },false,33);
        body=Place(new TextBox{Multiline=true,MaxLength=10000000,AcceptsReturn=true,ScrollBars=ScrollBars.Vertical,BackColor=White,ForeColor=Ink,BorderStyle=BorderStyle.FixedSingle,Font=FontOf("Georgia",18),ReadOnly=true},31,178,799,H-331);
        state=LabelAt("Читаю PDF…",31,H-145,798,51,14,false,Muted);
        LabelAt("Можно исправить текст вручную. После смены настроек нажмите «Собрать заново». Иллюстрации и сложные таблицы остаются в PDF.",31,H-94,550,72,13,false,Muted);
        save=ButtonAt("Сохранить EPUB",638,H-75,192,()=>{
            if(source==null||String.IsNullOrWhiteSpace(title.Text))return;
            string dest=Path.Combine(lib.Root,Guid.NewGuid().ToString("N")+".epub");
            try{
                Reflow.Write(dest,title.Text,body.Text);
                string name=String.Join(" ",title.Text.Split(Path.GetInvalidFileNameChars(),StringSplitOptions.RemoveEmptyEntries)).Trim().Trim('.');
                if(name.Length>78)name=name.Substring(0,78);
                using(var input=File.OpenRead(dest))lib.Store(name+".epub",input.Length,null,input);
                DialogResult=DialogResult.OK;Close();
            }finally{if(File.Exists(dest))File.Delete(dest);}
        },true,45);save.Enabled=false;
        FormClosed+=(s,e)=>stop.Cancel();Shown+=LoadPreview;
    }
    void Render(){
        body.ReadOnly=false;body.Text=Reflow.Flow(source,headers.Checked,hyphens.Checked,columns.Checked,lines.Checked,notes.Checked);body.Modified=false;
        state.Text="Страниц — "+source.Pages.Count+". Распознавание Windows — "+source.Scans+". Без текста — "+source.Empty+".\r\nУбрано колонтитулов и номеров — "+source.Removed+". Склеено переносов — "+source.Joined+". Вынесено сносок — "+source.Notes+".";
        save.Enabled=body.TextLength>0;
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
