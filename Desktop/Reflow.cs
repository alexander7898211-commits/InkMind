using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.IO.Compression;
using Pig=UglyToad.PdfPig;

namespace InkMind {
public static class Reflow {
    public sealed class Line {
        public string Text;
        public double X,End,Y,H;
    }
    public sealed class Preview {
        public List<List<Line>> Pages=new List<List<Line>>();
        public int Scans,Empty;
    }
    static double Median(IEnumerable<double> numbers,double fallback){
        var a=numbers.OrderBy(n=>n).ToArray();
        return a.Length>0?a[a.Length/2]:fallback;
    }
    static List<Line> Rows(Pig.Content.Page page){
        var words=page.GetWords().Where(w=>!String.IsNullOrWhiteSpace(w.Text)).OrderByDescending(w=>w.BoundingBox.Bottom).ToList();
        var rows=new List<List<Pig.Content.Word>>();
        double baseline=0;
        foreach(var word in words){
            double h=word.BoundingBox.Height;
            if(rows.Count==0||Math.Abs(word.BoundingBox.Bottom-baseline)>Math.Max(1.7,h*0.4)){
                rows.Add(new List<Pig.Content.Word>());baseline=word.BoundingBox.Bottom;
            }
            rows.Last().Add(word);
        }
        var result=new List<Line>();
        foreach(var r in rows){
            var parts=r.OrderBy(w=>w.BoundingBox.Left).ToList();
            double h=Median(parts.Select(w=>w.BoundingBox.Height),10);
            var line=new Line{X=parts[0].BoundingBox.Left,Y=page.Height-r[0].BoundingBox.Bottom,H=h,Text=""};
            foreach(var w in parts){
                double gap=w.BoundingBox.Left-line.End;
                if(line.Text!=""&&gap>Math.Max(h*3.4,page.Width*0.07)){
                    result.Add(line);
                    line=new Line{X=w.BoundingBox.Left,Y=line.Y,H=h,Text=""};
                }
                line.Text+=(line.Text.Length==0||Regex.IsMatch(w.Text,@"^[,.;:!?%)»]")?"":" ")+w.Text;
                line.End=w.BoundingBox.Right;
            }
            result.Add(line);
        }
        return result;
    }
    public static async Task<Preview> Read(string path,IProgress<string> progress,CancellationToken cancel){
        var doc=new Preview();
        using(var text=Pig.PdfDocument.Open(path)){
            if(text.IsEncrypted)throw new NotSupportedException("Защищённые PDF оставляем в исходном виде.");
            PdfBook render=null;
            int volume=0;
            try{
                for(int i=1;i<=text.NumberOfPages;i++){
                    cancel.ThrowIfCancellationRequested();
                    progress.Report("Разбор страницы "+i+" из "+text.NumberOfPages);
                    List<Line> rows=Rows(text.GetPage(i));
                    if(rows.Sum(x=>x.Text.Length)<5){
                        progress.Report("Распознавание Windows · "+i+" из "+text.NumberOfPages);
                        if(render==null)render=await PdfBook.Open(path);
                        var ocr=await render.Scan(i-1);doc.Scans++;
                        if(ocr.Count>0)rows=ocr;
                    }
                    if(rows.Count==0)doc.Empty++;
                    volume+=rows.Sum(l=>l.Text.Length);
                    if(volume>9000000)throw new InvalidDataException("Слишком большой текст для EPUB. Разделите PDF на тома.");
                    doc.Pages.Add(rows);
                }
            }finally{if(render!=null)render.Dispose();}
        }
        return doc;
    }
    static string Key(Line line){return Regex.Replace(line.Text.Trim().ToLowerInvariant(),@"[\d\s]+"," ").Trim();}
    static bool Heading(string s){return s.Length<110 && Regex.IsMatch(s,@"^(глава|часть|раздел|книга|пролог|эпилог|chapter|part|введение|заключение)(?:\s|$|\.)",RegexOptions.IgnoreCase);}
    public static string Flow(Preview doc,bool headers,bool hyphens,bool columns,bool keepLines=false){
        var repeat=new Dictionary<string,int>();
        foreach(var page in doc.Pages.Where(p=>p.Count>=5)){
            foreach(var key in new[]{Key(page.First()),Key(page.Last())}.Distinct()){
                if(key.Length>2&&key.Length<90){int n;repeat.TryGetValue(key,out n);repeat[key]=n+1;}
            }
        }
        var result=new StringBuilder();Line prev=null;bool lastShort=false;
        foreach(var raw in doc.Pages){
            var rows=raw.Where((r,i)=>{
                if(!headers||raw.Count<3||i!=0&&i!=raw.Count-1)return true;
                if(Regex.IsMatch(r.Text,@"^\s*[-–—]?\s*\d{1,5}\s*[-–—]?\s*$"))return false;
                int n;
                return !repeat.TryGetValue(Key(r),out n)||n<Math.Max(2,doc.Pages.Count/3);
            }).ToList();
            if(rows.Count==0)continue;
            double mid=(rows.Min(x=>x.X)+rows.Max(x=>x.End))*0.5;
            var groups=columns?new[]{rows.Where(r=>r.X<mid).ToList(),rows.Where(r=>r.X>=mid).ToList()}:new[]{rows};
            foreach(var lines in groups.Where(group=>group.Count>0)){
                double h=Math.Max(1,Median(lines.Select(l=>l.H),10));
                double left=lines.Min(l=>l.X),right=lines.Max(l=>l.End);
                var diffs=lines.Skip(1).Select((v,i)=>v.Y-lines[i].Y).Where(g=>g>h*0.7);
                double step=Median(diffs,h*1.35);
                bool first=true;
                foreach(var line in lines){
                    string s=line.Text.Trim().Replace("\u00ad","-");
                    if(s=="")continue;
                    bool title=Heading(s)||(line.H>h*1.32&&s.Length<100);
                    bool newPara=title||Regex.IsMatch(s,@"^[—•]\s")||lastShort
                        ||(line.X-left>h*0.92&&line.X<right-h*4)
                        ||(!first&&prev!=null&&line.Y-prev.Y>step*1.43);
                    if(result.Length>0){
                        bool join=!keepLines&&hyphens&&!title&&prev!=null&&Regex.IsMatch(prev.Text,@"\p{L}[-‐]$")&&Char.IsLower(s[0]);
                        if(keepLines)result.Append("\r\n\r\n");
                        else if(join)result.Length-=1;
                        else if(!newPara||first&&!lastShort&&!title&&Char.IsLower(s[0]))result.Append(" ");
                        else result.Append("\r\n\r\n");
                    }
                    result.Append(s);
                    lastShort=title||(line.End<right-Math.Max(h*2.7,(right-left)*0.14)&&Regex.IsMatch(s,@"[.!?:;»…)”]$"));
                    prev=line;first=false;
                }
            }
        }
        return result.ToString();
    }

    // Standard EPUB 3 with UTF-8 XHTML, navigable section list and stored first member.
    public static void Write(string path,string title,string text){
        var paragraphs=Regex.Split(text.Trim(),@"(?:\r?\n\s*)+").Where(s=>s.Trim().Length>0).ToArray();
        if(paragraphs.Length==0)throw new InvalidDataException("Нет текста для книги.");
        XNamespace op="http://www.idpf.org/2007/opf",dc="http://purl.org/dc/elements/1.1/",x="http://www.w3.org/1999/xhtml",ep="http://www.idpf.org/2007/ops";
        var manifest=new XElement(op+"manifest",new XElement(op+"item",new XAttribute("id","nav"),new XAttribute("properties","nav"),new XAttribute("href","nav.xhtml"),new XAttribute("media-type","application/xhtml+xml")));
        var spine=new XElement(op+"spine");var nav=new XElement(x+"ol");
        var identifier="urn:uuid:"+Guid.NewGuid();
        var data=new List<KeyValuePair<string,string>>();
        data.Add(new KeyValuePair<string,string>("mimetype","application/epub+zip"));
        data.Add(new KeyValuePair<string,string>("META-INF/container.xml","<container version=\"1.0\" xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\"><rootfiles><rootfile full-path=\"book.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles></container>"));
        int n=0,pos=0;
        while(pos<paragraphs.Length){
            string id="part"+(++n),href=id+".xhtml";
            string caption=Heading(paragraphs[pos])?paragraphs[pos]:(n==1?title:"Часть "+n);
            var body=new XElement(x+"body");int chars=0;
            do{
                string p=paragraphs[pos++];chars+=p.Length;
                body.Add(new XElement(x+(Heading(p)?"h2":"p"),p));
            }while(pos<paragraphs.Length&&chars<34000&&(!Heading(paragraphs[pos])||chars<800));
            manifest.Add(new XElement(op+"item",new XAttribute("id",id),new XAttribute("href",href),new XAttribute("media-type","application/xhtml+xml")));
            spine.Add(new XElement(op+"itemref",new XAttribute("idref",id)));
            nav.Add(new XElement(x+"li",new XElement(x+"a",new XAttribute("href",href),caption)));
            var page=new XElement(x+"html",new XElement(x+"head",new XElement(x+"title",caption)),body);
            data.Add(new KeyValuePair<string,string>(href,page.ToString(SaveOptions.DisableFormatting)));
        }
        var toc=new XElement(x+"html",new XAttribute(XNamespace.Xmlns+"epub",ep),new XElement(x+"head",new XElement(x+"title",title)),new XElement(x+"body",new XElement(x+"nav",new XAttribute(ep+"type","toc"),nav)));
        data.Add(new KeyValuePair<string,string>("nav.xhtml",toc.ToString()));
        var package=new XElement(op+"package",new XAttribute("unique-identifier","uid"),new XAttribute("version","3.0"),
            new XElement(op+"metadata",new XAttribute(XNamespace.Xmlns+"dc",dc),new XElement(dc+"identifier",new XAttribute("id","uid"),identifier),
            new XElement(dc+"title",title),new XElement(dc+"language","ru"),new XElement(op+"meta",new XAttribute("property","dcterms:modified"),DateTime.UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'"))),manifest,spine);
        data.Add(new KeyValuePair<string,string>("book.opf",package.ToString()));
        if(data.Sum(p=>Encoding.UTF8.GetByteCount(p.Value))>9800000)throw new InvalidDataException("Разделите текст на несколько томов.");
        // ZipArchive.Create in .NET Framework deflates even "NoCompression".
        // A minimal ZIP seed contains just the required uncompressed mimetype.
        using(var file=new FileStream(path,FileMode.CreateNew,FileAccess.Write)){
            var seed=Convert.FromBase64String("UEsDBBQAAAAAAAAAIQBvYassFAAAABQAAAAIAAAAbWltZXR5cGVhcHBsaWNhdGlvbi9lcHViK3ppcFBLAQIUABQAAAAAAAAAIQBvYassFAAAABQAAAAIAAAAAAAAAAAAAACAAQAAAABtaW1ldHlwZVBLBQYAAAAAAQABADYAAAA6AAAAAAA=");
            file.Write(seed,0,seed.Length);
        }
        using(var z=ZipFile.Open(path,ZipArchiveMode.Update)){
            foreach(var pair in data.Skip(1)){
                var member=z.CreateEntry(pair.Key,pair.Key=="mimetype"?CompressionLevel.NoCompression:CompressionLevel.Optimal);
                using(var writer=new StreamWriter(member.Open(),new UTF8Encoding(false)))writer.Write(pair.Value);
            }
        }
    }
}
}
