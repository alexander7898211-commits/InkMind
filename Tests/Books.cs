using System;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using InkMind;

class BookTests {
    static void Check(bool ok,string name){if(!ok)throw new InvalidDataException("Test failed "+name);}
    static Reflow.Line Line(string text,double size,double y){
        return new Reflow.Line{Text=text,H=size,Size=size,X=60,End=text=="1"?65:430,Y=y,PageHeight=800};
    }
    static void Main(){Run().GetAwaiter().GetResult();}
    static async Task Run(){
        string dir=Path.GetFullPath("build/fixtures");
        foreach(string ext in new[]{"docx","epub","fb2","xlsx","pptx"}){
            string body=BookIO.Read(Path.Combine(dir,"Test."+ext));
            Console.WriteLine(ext+" · "+body.Length);
            Check(body.Length>3,ext);
        }
        var edges=await Reflow.Read(Path.Combine(dir,"Boundaries.pdf"),new Progress<string>(),CancellationToken.None);
        string clean=Reflow.Flow(edges,true,true,false);
        Console.WriteLine(clean);
        Check(clean.Contains("жильца,")&&clean.Contains("по-прежнему"),"word and true hyphen across break");
        Check(clean.Contains("мы и поныне")&&clean.Contains("Примечания")&&clean.EndsWith("первой главе."),"footnote outside the narrative");
        Check(edges.Removed==3&&edges.Joined==2&&edges.Notes==1,"reflow diagnostics");
        Check(clean.Contains("Глава 2")&&clean.Contains("1984")&&clean.Contains("2026")&&clean.Contains("1 км"),"retain real numbers");
        Check(!Reflow.Flow(edges,true,true,false,false,false).Contains("Примечания"),"leave original notes");
        Check(Reflow.Flow(edges,true,true,false)==clean,"deterministic rebuild");
        string resultFile=Path.Combine(dir,"Edges-"+Guid.NewGuid().ToString("N")+".epub");
        Reflow.Write(resultFile,"На стыке страниц",clean);
        string roundtrip=BookIO.Read(resultFile);
        Check(roundtrip.Contains("жильца,")&&roundtrip.Contains("мы и поныне")&&roundtrip.Contains("Примечания"),"round-trip boundaries");
        var joined=new Reflow.Preview();
        joined.Pages.Add(new System.Collections.Generic.List<Reflow.Line> {new Reflow.Line{Text="Лицо нового жиль-",H=13,End=410,Y=420}});
        joined.Pages.Add(new System.Collections.Generic.List<Reflow.Line> {new Reflow.Line{Text="1 ца, которого встретили 2 мая.",H=13,End=410,Y=15}});
        Check(Reflow.Flow(joined,true,true,false)=="Лицо нового жильца, которого встретили 2 мая.","inline page label");
        Check(Reflow.Flow(joined,false,true,false,true).Contains("1 ца,"),"raw mode");
        var raised=new Reflow.Preview();
        raised.Pages.Add(new System.Collections.Generic.List<Reflow.Line>{
            Line("Новый жиль-",12,50),Line("1",8,58),Line("ца, мы и",12,64),
            Line("1",6.5,650),Line("В начале становле-",10,655)});
        raised.Pages.Add(new System.Collections.Generic.List<Reflow.Line>{
            Line("поныне помним.",12,50),Line("Об этом писали в 1919 году.",12,65),
            Line("ния личности.",10,680)});
        string reference=Reflow.Flow(raised,true,true,false);
        Check(raised.Notes==1&&raised.References==1&&reference.Contains("жильца, мы и поныне")&&reference.EndsWith("становления личности."),"raised reference and continued footnote");
        var file=Path.Combine(dir,"Paper.pdf");
        using(var render=await PdfBook.Open(file)){
            using(var view=await render.Page(0,600)){Check(view.Width==600,"render");}
            try{var scan=await render.Scan(0);Console.WriteLine("OCR lines = "+scan.Count+"; Russian recognized = "+scan.Any(l=>l.Text.Contains("Второй")));}
            catch(Exception e){Console.WriteLine("OCR unavailable: "+e.Message);}
        }
        var doc=await Reflow.Read(file,new Progress<string>(),CancellationToken.None);
        string text=Reflow.Flow(doc,true,true,false);
        Console.WriteLine(text.Substring(0,Math.Min(text.Length,480)));
        Check(text.Contains("астролябия"),"hyphen");
        Check(!text.Contains("ЗАГОЛОВОК КНИГИ"),"header");
        Check(Reflow.Flow(doc,false,true,false,true).Contains("астро-\r\n\r\nлябия"),"line mode");
        Check(text.Contains("\r\n\r\nВторой абзац"),"paragraph");
        string epub=Path.Combine(dir,"Flow-"+Guid.NewGuid().ToString("N")+".epub");
        Reflow.Write(epub,"Перенос & абзацы",text);
        string copy=BookIO.Read(epub);
        Check(copy.Contains("астролябия")&&copy.Contains("Второй абзац"),"EPUB");
        Console.WriteLine("OK PDF rendering, text, paragraphs, EPUB. "+Path.GetFileName(epub));
    }
}
