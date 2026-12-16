using System;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using InkMind;

class BookTests {
    static void Check(bool ok,string name){if(!ok)throw new InvalidDataException("Test failed "+name);}
    static void Main(){Run().GetAwaiter().GetResult();}
    static async Task Run(){
        string dir=Path.GetFullPath("build/fixtures");
        foreach(string ext in new[]{"docx","epub","fb2","xlsx","pptx"}){
            string body=BookIO.Read(Path.Combine(dir,"Test."+ext));
            Console.WriteLine(ext+" · "+body.Length);
            Check(body.Length>3,ext);
        }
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
