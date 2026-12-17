using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Threading.Tasks;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;
using System.IO.Compression;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Net;
using System.Windows.Forms;
using Windows.Data.Pdf;
using Windows.Storage.Streams;
using Windows.Media.Ocr;
using Windows.Graphics.Imaging;
using Windows.Globalization;

namespace InkMind {
public sealed class PdfBook:IDisposable {
    Stream input;
    IRandomAccessStream view;
    public PdfDocument Document;
    public static async Task<PdfBook> Open(string path){
        var b=new PdfBook();
        try{b.input=File.OpenRead(path);b.view=b.input.AsRandomAccessStream();b.Document=await PdfDocument.LoadFromStreamAsync(b.view);return b;}
        catch{b.Dispose();throw;}
    }
    async Task<InMemoryRandomAccessStream> Render(int index,int width){
        using(var page=Document.GetPage((uint)index)){
            var output=new InMemoryRandomAccessStream();
            var size=page.Size;
            uint w=(uint)Math.Max(2,Math.Min(width,3000*size.Width/Math.Max(1,size.Height)));
            var opts=new PdfPageRenderOptions{DestinationWidth=w,DestinationHeight=(uint)Math.Max(1,Math.Min(3000,Math.Round(w*size.Height/Math.Max(1,size.Width))))};
            await page.RenderToStreamAsync(output,opts);
            output.Seek(0);return output;
        }
    }
    public async Task<Bitmap> Page(int index,int width){
        using(var image=await Render(index,width))using(var stream=image.AsStreamForRead())using(var bitmap=new Bitmap(stream))return new Bitmap(bitmap);
    }
    public async Task<List<Reflow.Line>> Scan(int index){
        var engine=OcrEngine.TryCreateFromLanguage(new Language("ru-RU"))??OcrEngine.TryCreateFromUserProfileLanguages();
        if(engine==null)throw new NotSupportedException("Для сканов нужен язык распознавания текста Windows.");
        using(var image=await Render(index,1700)){
            var decoder=await BitmapDecoder.CreateAsync(image);
            using(var bitmap=await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8,BitmapAlphaMode.Premultiplied)){
                var result=await engine.RecognizeAsync(bitmap);
                return result.Lines.Where(l=>l.Words.Count>0).Select(l=>new Reflow.Line{
                    Text=l.Text, Width=bitmap.PixelWidth, PageHeight=bitmap.PixelHeight, X=l.Words.Min(w=>w.BoundingRect.X), End=l.Words.Max(w=>w.BoundingRect.X+w.BoundingRect.Width),
                    Y=l.Words.Average(w=>w.BoundingRect.Y), H=l.Words.Average(w=>w.BoundingRect.Height)
                }).ToList();
            }
        }
    }
    public void Dispose(){if(view!=null)view.Dispose();if(input!=null)input.Dispose();}
}

public static class BookIO {
    public static string TextFile(string path){
        var b=File.ReadAllBytes(path);
        try{
            if(b.Length>2&&b[0]==255&&b[1]==254)return Encoding.Unicode.GetString(b,2,b.Length-2);
            return new UTF8Encoding(false,true).GetString(b).TrimStart('\ufeff');
        }catch(DecoderFallbackException){return Encoding.GetEncoding(1251).GetString(b);}
    }
    static string Local(XElement e){return e.Name.LocalName.ToLowerInvariant();}
    static string Attr(XElement e,string key){return e==null?"":(string)e.Attributes().FirstOrDefault(a=>a.Name.LocalName==key)??"";}
    static XDocument Xml(Stream s){
        using(var reader=XmlReader.Create(s,new XmlReaderSettings{DtdProcessing=DtdProcessing.Ignore,XmlResolver=null,MaxCharactersInDocument=32000000,MaxCharactersFromEntities=2048}))
            return XDocument.Load(reader);
    }
    static XDocument Part(ZipArchive z,string path){
        var piece=z.GetEntry(path);
        if(piece==null||piece.Length>32000000)throw new InvalidDataException("Нет раздела "+path);
        using(var s=piece.Open())return Xml(s);
    }
    static string Relative(string root,string href){
        var uri=new Uri(new Uri("https://book.invalid/"+root),href);
        if(uri.Host!="book.invalid")throw new InvalidDataException();
        return Uri.UnescapeDataString(uri.AbsolutePath.TrimStart('/'));
    }
    static string Package(ZipArchive z){
        return Attr(Part(z,"META-INF/container.xml").Descendants().First(e=>Local(e)=="rootfile"),"full-path");
    }
    static string Paragraphs(XContainer doc){
        var names=new HashSet<string>("p h h1 h2 h3 h4 h5 h6 li tr blockquote v subtitle".Split(' '));
        var lines=doc.Descendants().Where(e=>names.Contains(Local(e))&&!e.Descendants().Any(a=>names.Contains(Local(a))))
            .Select(e=>Regex.Replace(e.Value,@"\s+"," ").Trim()).Where(s=>s.Length>0).ToArray();
        return string.Join("\n\n",lines);
    }
    public static string Read(string path,FlowBook layout=null){
        string type=Library.Format(path);
        if(type=="fb2"){
            using(var file=File.OpenRead(path)){var xml=Xml(file);return string.Join("\n\n",xml.Descendants().Where(e=>Local(e)=="body").Select(Paragraphs));}
        }
        if(type=="epub"||type=="docx"||type=="odt"||type=="pptx"||type=="xlsx"){
            using(var z=ZipFile.OpenRead(path)){
                if(z.Entries.Count>12000||z.Entries.Sum(e=>e.Length)>500000000)throw new InvalidDataException("Слишком большой архив.");
                if(type=="docx")return Paragraphs(Part(z,"word/document.xml"));
                if(type=="odt")return Paragraphs(Part(z,"content.xml"));
                if(type=="pptx")return string.Join("\n\n",z.Entries.Where(x=>Regex.IsMatch(x.FullName,@"^ppt/slides/slide\d+\.xml$")).OrderBy(x=>x.FullName.Length).ThenBy(x=>x.FullName).Select(x=>Paragraphs(Part(z,x.FullName))));
                if(type=="xlsx"){
                    var shared=z.GetEntry("xl/sharedStrings.xml")==null?new string[0]:Part(z,"xl/sharedStrings.xml").Descendants().Where(e=>Local(e)=="si").Select(e=>e.Value).ToArray();
                    var sb=new StringBuilder();
                    foreach(var sheet in z.Entries.Where(x=>Regex.IsMatch(x.FullName,@"^xl/worksheets/sheet\d+\.xml$"))){
                        foreach(var row in Part(z,sheet.FullName).Descendants().Where(x=>Local(x)=="row")){
                            foreach(var cell in row.Elements().Where(x=>Local(x)=="c")){
                                var c=cell.Elements().FirstOrDefault(e=>Local(e)=="v"||Local(e)=="is");int i;
                                if(c!=null)sb.Append((Attr(cell,"t")=="s"&&int.TryParse(c.Value,out i)&&i>=0&&i<shared.Length?shared[i]:c.Value)+"   ");
                            }
                            sb.AppendLine();if(sb.Length>10000000)throw new InvalidDataException();
                        }
                    }
                    return sb.ToString();
                }
                string root=Package(z);
                var package=Part(z,root);
                var manifest=package.Descendants().Where(e=>Local(e)=="item").ToDictionary(e=>Attr(e,"id"),e=>Attr(e,"href"));
                var text=new StringBuilder();
                foreach(var e in package.Descendants().Where(e=>Local(e)=="itemref")){
                    string href;
                    if(!manifest.TryGetValue(Attr(e,"idref"),out href))continue;
                    string file=Relative(root,href);
                    try{
                        var xml=Part(z,file);var body=xml.Descendants().FirstOrDefault(x=>Local(x)=="body");
                        if(body!=null && Attr(body,"data-inkmind")=="flow1") {
                            FlowBook.Append(body,text,layout);
                        }else if(body!=null){var value=Paragraphs(body);text.Append(value.Length>0?value:body.Value).Append("\n\n");}
                    }catch(XmlException){using(var r=new StreamReader(z.GetEntry(file).Open()))text.Append(Plain(r.ReadToEnd())).Append("\n\n");}
                    if(text.Length>10000000)throw new InvalidDataException("Слишком большой текст.");
                }
                return text.ToString();
            }
        }
        if(type=="html"||type=="htm")return Plain(TextFile(path));
        if(type=="rtf"){using(var box=new RichTextBox()){box.LoadFile(path);return box.Text;}}
        return TextFile(path);
    }
    static string Plain(string html){
        string s=Regex.Replace(html,@"(?is)<(script|style|head)\b.*?</\1>","");
        return WebUtility.HtmlDecode(Regex.Replace(Regex.Replace(s,@"(?i)</?(p|br|div|h\d)\b[^>]*>","\n"),"<[^>]*>",""));
    }
    public static bool IsImage(string ext){return " jpg jpeg heic heif gif png bmp webp tif tiff ".Contains(" "+ext+" ");}
    public static async Task<Bitmap> ImageFile(string path){
        using(var input=File.OpenRead(path))using(var stream=input.AsRandomAccessStream()){
            var decoder=await BitmapDecoder.CreateAsync(stream);
            double factor=Math.Min(1,3200.0/Math.Max(decoder.PixelWidth,decoder.PixelHeight));
            uint w=(uint)Math.Max(1,Math.Round(decoder.PixelWidth*factor)),h=(uint)Math.Max(1,Math.Round(decoder.PixelHeight*factor));
            var pixels=await decoder.GetPixelDataAsync(BitmapPixelFormat.Bgra8,BitmapAlphaMode.Ignore,new BitmapTransform{ScaledWidth=w,ScaledHeight=h},ExifOrientationMode.IgnoreExifOrientation,ColorManagementMode.DoNotColorManage);
            var bmp=new Bitmap((int)w,(int)h,PixelFormat.Format32bppRgb);
            var bits=bmp.LockBits(new Rectangle(0,0,(int)w,(int)h),ImageLockMode.WriteOnly,bmp.PixelFormat);
            var buf=pixels.DetachPixelData();System.Runtime.InteropServices.Marshal.Copy(buf,0,bits.Scan0,buf.Length);bmp.UnlockBits(bits);return bmp;
        }
    }
    static byte[] Embedded(string path,string type){
        if(type=="epub")using(var z=ZipFile.OpenRead(path)){
            var root=Package(z);var doc=Part(z,root);
            string key=Attr(doc.Descendants().FirstOrDefault(e=>Attr(e,"name")=="cover"),"content");
            var item=doc.Descendants().FirstOrDefault(e=>Local(e)=="item"&&((key!=""&&Attr(e,"id")==key)||Attr(e,"properties").Contains("cover-image")));
            if(item==null)return null;
            var p=z.GetEntry(Relative(root,Attr(item,"href")));if(p==null||p.Length>8000000)return null;
            using(var s=p.Open())using(var m=new MemoryStream()){s.CopyTo(m);return m.ToArray();}
        }
        if(type=="fb2")using(var s=File.OpenRead(path)){
            var doc=Xml(s);var key=Attr(doc.Descendants().FirstOrDefault(e=>Local(e)=="image"&&e.Ancestors().Any(a=>Local(a)=="coverpage")),"href").TrimStart('#');
            var b=doc.Descendants().FirstOrDefault(e=>Local(e)=="binary"&&Attr(e,"id")==key);
            if(b!=null&&b.Value.Length<10000000)return Convert.FromBase64String(b.Value);
        }
        return null;
    }
    public static async Task Cover(Library lib,Item item){
        string dest=Path.Combine(lib.Cache,item.hash+".jpg"),type=Library.Format(item.name),path=lib.PathOf(item);
        if(File.Exists(dest))return;
        try{
            Bitmap bitmap=null;
            if(type=="pdf"){using(var pdf=await PdfBook.Open(path))bitmap=await pdf.Page(0,240);}
            else if(IsImage(type)){bitmap=await ImageFile(path);}
            else{
                var data=Embedded(path,type);if(data==null)return;
                using(var s=new MemoryStream(data))using(var img=Image.FromStream(s))bitmap=new Bitmap(img);
            }
            using(bitmap)using(var thumb=new Bitmap(240,Math.Max(1,Math.Min(450,(int)(240.0*bitmap.Height/bitmap.Width))))){
                using(var g=Graphics.FromImage(thumb)){g.Clear(Color.White);g.InterpolationMode=InterpolationMode.HighQualityBicubic;g.DrawImage(bitmap,0,0,thumb.Width,thumb.Height);}
                thumb.Save(dest,ImageFormat.Jpeg);
            }
        }catch(Exception){}
    }
}
}
