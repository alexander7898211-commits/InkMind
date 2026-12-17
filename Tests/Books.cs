using System;
using System.IO;
using System.IO.Compression;
using System.Xml.Linq;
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
        var original=await Reflow.Read(Path.Combine(dir,"Chapters.pdf"),new Progress<string>(),CancellationToken.None);
        var options=new Reflow.Options();
        string draft=Reflow.Flow(original,true,true,false,false,true,options);
        Check(original.Chapters==2&&original.Subchapters==2&&original.Linked==4,"outline and footnote detection");
        Check(draft.Contains("# Глава 4")&&draft.Contains("## Острова")&&draft.Contains("## 5.2 Возвращение"),"preserve source numbering");
        Check(draft.Contains("астролябия[^1.1], рядом")&&draft.Contains("берег[^2.2]")&&draft.Contains("1984 год"),"superscript geometry and bracketed note");
        options.Number=true;
        var marked=Reflow.Flow(original,true,true,false,false,true,options);
        Check(marked.Contains("## 4.1 Острова")&&marked.Contains("## 5.2 Возвращение"),"fill missing numbers only");
        Check(Reflow.Flow(original,true,true,false,false,true,options)==marked,"no mutations on refresh");
        string output=Path.Combine(dir,"Notes-"+Guid.NewGuid().ToString("N")+".epub");
        Reflow.Write(output,"Атлас моря",marked,options);
        var flow=new FlowBook();
        string page=BookIO.Read(output,flow);
        Check(flow.Blocks.Count(b=>b.Level==1&&b.Center)==2&&flow.Blocks.Count(b=>b.Level==2&&b.Center)==2,"heading layout");
        Check(!page.Contains("[^")&&!page.Contains("прибор")&&page.Contains("астролябия¹,")&&flow.Notes.Count==4,"notes separated");
        Check(flow.Notes[0].Note.Contains("Старинный")&&flow.Notes[2].Note.Contains("меди")&&flow.Notes.All(n=>page[n.Start]=='¹'||page[n.Start]=='²'),"page-local numbering");
        var tilt=flow.Blocks.Where(b=>b.Italics!=null).SelectMany(b=>b.Italics).ToList();
        Check(tilt.Count==2&&tilt.All(r=>page.Substring(r.First,r.Length)=="астролябия"),"PDF italics stop before superscript on both pages");
        using(var z=ZipFile.OpenRead(output)){
            XNamespace x="http://www.w3.org/1999/xhtml",ep="http://www.idpf.org/2007/ops";
            using(var stream=z.GetEntry("nav.xhtml").Open()){
                var toc=XDocument.Load(stream);
                Check(toc.Descendants(x+"ol").Count()==3&&toc.Descendants(x+"a").Count()==4,"two-level EPUB navigation");
            }
            foreach(var entry in z.Entries.Where(e=>e.FullName.StartsWith("part"))){
                using(var stream=entry.Open()){
                    var xml=XDocument.Load(stream);
                    Check(xml.Descendants(x+"em").Any(e=>e.Value=="астролябия"),"EPUB emphasis");
                    var links=xml.Descendants(x+"a").Where(a=>(string)a.Attribute(ep+"type")=="noteref").ToArray();
                    Check(links.Length==2&&links.All(a=>xml.Descendants(x+"aside").Any(d=>"#"+(string)d.Attribute("id")== (string)a.Attribute("href"))),"references resolve locally");
                }
            }
        }
        string broken=Path.Combine(dir,Guid.NewGuid().ToString("N")+".epub");
        bool caught=false;
        try{Reflow.Write(broken,"Нет сноски","Слово[^1.3]",options);}catch(InvalidDataException){caught=true;}
        Check(caught&&!File.Exists(broken),"dangling footnote prevented");
        string left=Path.Combine(dir,Guid.NewGuid().ToString("N")+".epub");
        options.Center=false;
        Reflow.Write(left,"Проверка"," Фрагмент\r\n\r\n# 1. Название\r\n\r\n## 1.2 Подглава\r\n\r\nЕщё текст",options);
        var leftFlow=new FlowBook();
        BookIO.Read(left,leftFlow);
        Check(leftFlow.Blocks.Count(b=>b.Level>0)==2&&leftFlow.Blocks.All(b=>!b.Center),"manual levels and left alignment");
        options.NoteMode=1;
        string endnotes=Reflow.Flow(original,true,true,false,false,true,options);
        Check(endnotes.Contains("Примечания")&&!endnotes.Contains("[^"),"endnotes option");
        options.NoteMode=2;options.Chapters=false;
        string embedded=Reflow.Flow(original,true,true,false,false,true,options);
        Check(embedded.Contains("Старинный")&&!embedded.Contains("Примечания")&&!embedded.Contains("## "),"leave text and disable headings");
        Console.WriteLine("OK PDF headings, numbering, repeated notes, exact reference offsets and EPUB navigation.");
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
