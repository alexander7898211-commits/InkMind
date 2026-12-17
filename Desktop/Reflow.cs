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
    public sealed class Options {
        public bool Chapters=true,Center=true,Number;
        // 0: inline references, 1: endnotes, 2: keep original lines.
        public int NoteMode;
        // Transient only. Offsets refer to the editor's LF-normalized UTF-16 text.
        internal string Formatted;
        internal bool[] Italic;
    }
    sealed class Outline {
        int chapter,part;
        static readonly Regex Subsection=new Regex(@"^(?i:подглава\b|подраздел\b|section\b|subchapter\b|§)\s*|^\d{1,3}(?:\.\d{1,3})+\.?(?:\s+[\p{Lu}«]|$)");
        static readonly Regex Prefix=new Regex(@"^(?:(?:глава|часть|раздел|книга|подглава|подраздел|chapter|part|section|subchapter|§)\s*)?(?<n>\d{1,4})(?:\.(?<s>\d{1,3}))?(?:[.)\s:—–-]|$)",RegexOptions.IgnoreCase);
        readonly double major;
        public Outline(Preview source,double body){
            if(body<=0)return;
            // Learn the upper recurring heading size across different pages.
            // A one-off book title is often larger than its chapters.
            major=source.Pages.SelectMany(p=>p.Where(l=>l.Size>=body*1.12 && l.Text.Length<=110 &&
                (l.Bold||Heading(l.Text.Trim())||l.Width>0&&Math.Abs(l.X+l.End-l.Width)<l.Width*0.1))
                .Select(l=>Math.Round(l.Size,1)).Distinct())
                .GroupBy(size=>size).Where(group=>group.Count()>=2)
                .Select(group=>group.Key).OrderByDescending(size=>size).FirstOrDefault();
        }
        public int Level(Line l,string s,double body,double height){
            if(s.Length>130)return 0;
            if(Heading(s)||Regex.IsMatch(s,@"^(?:предисловие|послесловие|вступление|комментарии|приложение|preface|afterword)(?:$|\s+\p{L}{1,24}$)",RegexOptions.IgnoreCase))return 1;
            if(Subsection.IsMatch(s))return 2;
            double ratio=l.Size>0 && body>0?l.Size/body:l.H/height;
            bool center=l.Width>0 && Math.Abs(l.X+l.End-l.Width)<0.10*l.Width && (l.End-l.X)<l.Width*0.78;
            if(major>0&&l.Size>0 && (center||l.Bold||Heading(s)) && ratio>=0.97 && s.Length<105){
                if(l.Size>=major-0.1)return 1;
                if(ratio>1.06)return 2;
                if(l.Bold&&center&&ratio>1.01)return 2;
                return 0;
            }
            if(ratio>=1.35 || ratio>=1.1 && (center||l.Bold||s.Length<70)){
                if(Prefix.IsMatch(s)||ratio>=1.32)return 1;
                return 2;
            }
            if(center&&ratio>=0.97&&s.Length<82&&!Regex.IsMatch(s,@"[.,;?!—…]$") &&
               (l.Bold||Regex.IsMatch(s,@"^(?:[IVXLCDM]+|\d{1,3}|[\p{Lu}\s«»\-]{4,})$")))return 1;
            return 0;
        }
        public string Mark(int level,string title,bool number){
            var match=Prefix.Match(title);
            if(level==1){
                chapter=match.Success?Int32.Parse(match.Groups["n"].Value):chapter+1;
                part=0;
            }else{
                if(match.Groups["s"].Success)chapter=Int32.Parse(match.Groups["n"].Value);
                if(chapter<=0)chapter=1;
                part=match.Groups["s"].Success?Int32.Parse(match.Groups["s"].Value):part+1;
            }
            bool already=match.Success||Regex.IsMatch(title,@"^(?:(?:глава|часть|книга|раздел|подглава|chapter|part|section)\s+)?(?:[IVXLCDM]+\b|перв\w*|втор\w*|трет\w*|четв[её]рт\w*|пят\w*|шест\w*|седьм\w*|восьм\w*|девят\w*|десят\w*)",RegexOptions.IgnoreCase);
            if(number&&!already)title=(level==1?chapter+". ":chapter+"."+part+" ")+title;
            return (level==1?"# ":"## ")+title;
        }
    }

    static readonly Regex Reference=new Regex(@"\[\^(\d{1,6})\.(\d{1,3})\]");
    static string Tag(int page,string number){return "[^"+page+"."+number+"]";}
    static readonly Regex Label=new Regex(@"^(?:\[(\d{1,3})\]|(\d{1,3})[.)]?|(\*{1,3}))(?:\s+|$)(.*)$");
    static string NoteLabel(Match m){return m.Groups[1].Success?m.Groups[1].Value:m.Groups[2].Value;}
    static int LinkNotes(List<Line> rows,List<string> ids,int page,double type,double firstNote,bool linked){
        int count=0;
        var groups=ids.GroupBy(s=>s).Where(g=>g.Count()==1).Select(g=>g.Key).ToList();
        var candidates=groups.ToDictionary(s=>s,s=>new[]{s});
        for(int i=1;i<groups.Count;i++){
            string key=groups[i-1]+groups[i];
            if(!candidates.ContainsKey(key))candidates.Add(key,new[]{groups[i-1],groups[i]});
        }
        // The small line can contain several separated references above the
        // same baseline. Apply edits from right to left, using PDF word ends.
        var insertions=new Dictionary<Line,List<KeyValuePair<int,string>>>();
        var removed=new HashSet<Line>();
        for(int i=0;i<rows.Count;i++){
            Line line=rows[i];
            if(line.Y>=firstNote || line.TypeHeight>=type*0.82)continue;
            string[] labels;
            string value=Regex.Replace(line.Text,@"\s+","");
            if(!candidates.TryGetValue(value,out labels))continue;
            var target=rows.Skip(i+1).Take(12).Where(l=>l.TypeHeight>=type*0.9&&l.Y>=line.Y&&l.Y-line.Y<=type*0.85)
                .OrderBy(l=>Math.Max(0,Math.Max(l.X-line.X,line.X-l.End))).FirstOrDefault();
            if(target==null)continue;
            if(linked){
                if(target.Stops==null||target.Stops.Count==0)continue;
                var stop=target.Stops.OrderBy(t=>Math.Abs(t.Right-line.X)).First();
                if(Math.Abs(stop.Right-line.X)>type*0.95||stop.Offset<=0)continue;
                int at=stop.Offset;
                if(!insertions.ContainsKey(target))insertions.Add(target,new List<KeyValuePair<int,string>>());
                insertions[target].Add(new KeyValuePair<int,string>(at,string.Concat(labels.Select(label=>Tag(page,label)))));
            }
            count+=labels.Length;removed.Add(line);
        }
        rows.RemoveAll(removed.Contains);
        foreach(var pair in insertions)foreach(var position in pair.Value.OrderByDescending(x=>x.Key))
            pair.Key.Text=pair.Key.Text.Insert(position.Key,position.Value);
        if(linked){
            foreach(var l in rows.Where(l=>l.Y<firstNote)){
                l.Text=Regex.Replace(l.Text,@"(?<=[\p{L}»)”.,!?])\s*(?:\[(\d{1,3})\]|([⁰¹²³⁴⁵⁶⁷⁸⁹]{1,3}))",m=>{
                    string label=m.Groups[1].Success?m.Groups[1].Value:String.Concat(m.Groups[2].Value.Select(c=>"⁰¹²³⁴⁵⁶⁷⁸⁹".IndexOf(c).ToString()));
                    if(!groups.Contains(label))return m.Value;
                    count++;return Tag(page,label);
                });
            }
        }
        return count;
    }

    internal struct Stop { public float Right; public int Offset; }
    public sealed class Line {
        public double Width;
        public bool Bold;
        internal List<Stop> Stops;
        internal List<int> Slanted;
        internal string Original;
        internal Line Copy(){return (Line)MemberwiseClone();}
        public string Text;
        public double X,End,Y,H,Size,PageHeight;
        public double TypeHeight {get{return Size>0?Size:H;}}
    }
    public sealed class Preview {
        public List<List<Line>> Pages=new List<List<Line>>();
        public int Scans,Empty,Removed,Joined,Notes,References,Chapters,Subchapters,Linked;
    }
    static double Median(IEnumerable<double> numbers,double fallback){
        var a=numbers.OrderBy(n=>n).ToArray();
        return a.Length>0?a[a.Length/2]:fallback;
    }
    static readonly Regex SlantedName=new Regex(@"Italic|Oblique|Slanted|Kursiv|[-,]It(?:MT)?$",RegexOptions.IgnoreCase|RegexOptions.Compiled);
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
            double size=Median(parts.Select(w=>w.Letters.Count>0?w.Letters[0].PointSize:0),0);
            var line=new Line{X=parts[0].BoundingBox.Left,Y=page.Height-r[0].BoundingBox.Bottom,H=h,Size=size,PageHeight=page.Height,Width=page.Width,Text=""};
            foreach(var w in parts){
                double gap=w.BoundingBox.Left-line.End;
                if(line.Text!=""&&gap>Math.Max(h*3.4,page.Width*0.07)){
                    result.Add(line);
                    line=new Line{X=w.BoundingBox.Left,Y=line.Y,H=h,Size=size,PageHeight=page.Height,Width=page.Width,Text=""};
                }
                line.Text+=(line.Text.Length==0||Regex.IsMatch(w.Text,@"^[,.;:!?%)»]")?"":" ")+w.Text;
                int pos=line.Text.Length-w.Text.Length;
                foreach(var ch in w.Letters){
                    int len=ch.Value.Length;
                    if(ch.FontDetails.IsItalic||SlantedName.IsMatch(ch.FontName??"")){
                        if(line.Slanted==null)line.Slanted=new List<int>();
                        for(int k=0;k<len && pos+k<line.Text.Length;k++)line.Slanted.Add(pos+k);
                    }
                    pos+=len;
                }
                line.End=w.BoundingBox.Right;
                if(line.Stops==null){
                    line.Stops=new List<Stop>();
                    line.Bold=w.Letters.Count>0 && (w.Letters[0].FontName??"").IndexOf("Bold",StringComparison.OrdinalIgnoreCase)>=0;
                }
                line.Stops.Add(new Stop{Right=(float)line.End,Offset=line.Text.Length});
            }
            result.Add(line);
        }
        foreach(var line in result)if(line.Slanted!=null)line.Original=line.Text;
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
    static bool Heading(string s){return s.Length<110 && Regex.IsMatch(s,@"^(глава|часть|раздел|книга|пролог|эпилог|chapter|part|примечания|введение|заключение)(?:\s|$|\.)",RegexOptions.IgnoreCase);}
    static readonly Regex Number=new Regex(@"^\s*(?:стр\.?\s*)?[-–—]?\s*(\d{1,5})\s*[-–—]?\s*$",RegexOptions.IgnoreCase);
    static readonly Regex EndBreak=new Regex(@"\p{L}[-‐\u00ad]\s*$");
    static readonly Regex NumberAndRemainder=new Regex(@"^\s*(\d{1,3})\s+(\p{Ll}{1,16}(?:[.,;?!:»…]|\s|$).*)$");
    static bool IsPageNumber(List<Line> lines,int i,int pageIndex){
        var r=lines[i];
        var m=Number.Match(r.Text);
        if(!m.Success || lines.Count<2)return false;
        int n=Int32.Parse(m.Groups[1].Value);
        // Years and short standalone chapter titles require stronger evidence.
        if(n>=1000 && n<=2099 && Math.Abs(n-pageIndex)>24)return false;
        bool first=i==0, last=i==lines.Count-1;
        if(!first&&!last)return false;
        if(r.PageHeight<=0)return last && (n==pageIndex||n==pageIndex+1);
        double y=r.Y/r.PageHeight;
        if(last && y>0.905) return true;
        if(first && y<0.085 && n==pageIndex+1 && r.TypeHeight<=lines[1].TypeHeight*1.05) return true;
        return false;
    }
    static bool KeepDash(string previous,string next){
        if(previous.TrimEnd().EndsWith("\u00ad",StringComparison.Ordinal))return false;
        string stem=Regex.Match(previous,@"(\p{L}+)[-‐]\s*$").Groups[1].Value.ToLowerInvariant();
        string word=Regex.Match(next,@"^\p{L}+").Value.ToLowerInvariant();
        if(stem==word)return true;
        if(stem=="по" && Regex.IsMatch(word,@"(?:ому|ему|ски|цки|ьи)$"))return true;
        if(stem=="из" && (word=="за"||word=="под"))return true;
        if(stem=="кое" || stem=="военно" || stem=="научно" || stem=="северо" || stem=="юго")return true;
        return Regex.IsMatch(word,@"^(либо|нибудь|таки|ка|то)$") && Regex.IsMatch(stem,@"^(кто|что|как|где|почему|зачем|когда|како[йяе]|чем|чего|кого|всё|все|опять|так|всёж|скажи|дай|посмотри)$");
    }
    static string TrimSoft(string s){return s.Trim().Replace("\u00ad","-");}
    static void ContinueNote(List<Line> rows,List<string> notes,double bodySize){
        if(bodySize<=0||notes.Count==0)return;
        string previous=notes.Last();
        if(!Regex.IsMatch(previous,@"(?:\p{L}[-‐]|[,;:(–—])$"))return;
        for(int i=1;i<rows.Count;i++){
            var r=rows[i];
            if(r.PageHeight<=0||r.Y<r.PageHeight*0.57||r.Size<=0||r.Size>=bodySize*0.91||r.Size<bodySize*0.71)continue;
            if(rows[i-1].Size<bodySize*0.95||r.Y-rows[i-1].Y<bodySize*1.6)continue;
            if(!Regex.IsMatch(r.Text.Trim(),@"^(?:\p{Ll}|\d{3,4}[).])"))return;
            int k=i;
            while(k<rows.Count){
                var current=rows[k];
                if(Math.Abs(current.Size-r.Size)>r.Size*0.08 || (k>i && current.Y-rows[k-1].Y>r.Size*1.65))break;
                string t=TrimSoft(current.Text);
                if(EndBreak.IsMatch(previous)){
                    if(!KeepDash(previous,t))previous=previous.Substring(0,previous.Length-1);
                }else previous+=" ";
                previous+=t;
                k++;
            }
            notes[notes.Count-1]=previous;
            rows.RemoveRange(i,k-i);
            return;
        }
    }
    static int ExtractNotes(List<Line> rows,List<string> notes,int page,double bodySize,bool linked){
        if(rows.Count<2)return 0;
        double type=bodySize>0&&rows.Any(l=>l.Size>0)?bodySize:Math.Max(1,Median(rows.Select(r=>r.TypeHeight),10));
        var ids=new List<string>();
        double firstNote=Double.MaxValue;
        for(int i=1;i<rows.Count;i++){
            var row=rows[i];
            if(row.PageHeight<=0 || row.Y/row.PageHeight<0.32)continue;
            var marker=Label.Match(row.Text.Trim());
            if(!marker.Success)continue;
            bool next=i+1<rows.Count;
            bool lone=String.IsNullOrWhiteSpace(marker.Groups[4].Value);
            if(lone&&!next)continue;
            // A small reference floats over its line. A second, smaller number
            // with the same label starts a note, sometimes halfway down a page.
            bool raised=lone && row.Size>0 && row.Size<rows[i+1].Size*0.84 && rows[i+1].Y>row.Y &&
                        rows[i+1].Y-row.Y<type && rows[i+1].Size<type*0.93 &&
                        Math.Abs(rows[i+1].X-row.End)<type*1.6;
            if(!raised && row.Y/row.PageHeight<0.59)continue;
            bool small=(lone?rows[i+1]:row).TypeHeight<type*0.9;
            bool gap=row.Y-rows[i-1].Y>type*1.7;
            bool quote=lone&&Regex.IsMatch(rows[i+1].Text.TrimStart(),@"^(\.\.\.|…)");
            if(!(raised||small&&(gap||row.Y>=firstNote)||quote&&gap))continue;
            if(!raised && lone && Number.IsMatch(rows[i+1].Text))continue;
            var note=new StringBuilder("С. "+page+" · "+row.Text.Trim());
            int end=i+1;
            while(end<rows.Count){
                var r=rows[end];
                if(small && r.TypeHeight>=type*0.96)break;
                if(!small && end>i+1 && r.Y-rows[end-1].Y>type*2.15)break;
                string t=r.Text.Trim();
                if(Number.IsMatch(t) && end==rows.Count-1)break;
                if(end>i+1 && (Number.IsMatch(t) || Regex.IsMatch(t,@"^\[?\d{1,3}[\].)]\s")))break;
                if(small && !lone && end>=i+1 && Label.IsMatch(t) && Math.Abs(r.X-row.X)<type)break;
                if(t.Length>0 && Char.IsLower(t[0]) && EndBreak.IsMatch(rows[end-1].Text)){
                    if(!KeepDash(rows[end-1].Text,t))note.Length--;
                }else note.Append(" ");
                note.Append(TrimSoft(t));
                end++;
            }
            if(lone && end==i+1)continue;
            string id=marker.Groups[1].Success?marker.Groups[1].Value:marker.Groups[2].Value;
            if(id.Length>0)ids.Add(id);
            firstNote=Math.Min(firstNote,row.Y);
            notes.Add(note.ToString());
            rows.RemoveRange(i,end-i);
            i--;
        }
        if(ids.Count==0)return 0;
        return LinkNotes(rows,ids,page,type,firstNote,linked);
    }
    // Headings, reference markers and dehyphenation change offsets. Project emphasis
    // onto retained tokens of this specific line, never onto matching words elsewhere.
    static void MapEmphasis(Line line,string value,int offset,List<int> output){
        if(line.Slanted==null || line.Original==null)return;
        var source=line.Original.Replace('\u00ad','-');
        int first=value.IndexOf(source,StringComparison.Ordinal);
        if(first>=0){
            foreach(int i in line.Slanted)output.Add(offset+first+i);
            return;
        }
        var flags=new HashSet<int>(line.Slanted);
        string dest=Reference.Replace(value,m=>new string(' ',m.Length));
        int pos=0;
        foreach(Match token in Regex.Matches(source,@"[\p{L}\p{M}]+|\d+|[^\s]")){
            int start=dest.IndexOf(token.Value,pos,StringComparison.Ordinal);
            if(start<0)continue;
            for(int i=0;i<token.Length;i++)if(flags.Contains(token.Index+i))output.Add(offset+start+i);
            pos=start+token.Length;
        }
    }
    static void StoreEmphasis(Options options,string text,List<int> positions){
        options.Formatted=text.Replace("\r\n","\n");
        options.Italic=null;
        if(positions.Count==0)return;
        var mask=new bool[options.Formatted.Length];
        int n=0,clean=0;
        for(int i=0;i<text.Length;i++){
            if(text[i]=='\r'&&i+1<text.Length&&text[i+1]=='\n')continue;
            while(n<positions.Count&&positions[n]<i)n++;
            if(n<positions.Count&&positions[n]==i && !Char.IsWhiteSpace(text[i]))mask[clean]=true;
            clean++;
        }
        for(int i=1;i<mask.Length-1;i++)
            if(options.Formatted[i]==' '&&mask[i-1]&&mask[i+1])mask[i]=true;
        options.Italic=mask;
    }
    public static string Flow(Preview doc,bool headers,bool hyphens,bool columns,bool keepLines=false,bool moveNotes=true,Options options=null){
        doc.Chapters=doc.Subchapters=doc.Linked=0;
        var italicPositions=new List<int>();

        bool linked=options!=null&&options.NoteMode==0;
        if(options!=null)moveNotes=options.NoteMode!=2;
        doc.Removed=0;doc.Joined=0;doc.Notes=0;doc.References=0;
        double bodySize=doc.Pages.SelectMany(p=>p).Where(l=>l.Size>0).GroupBy(l=>Math.Round(l.Size,1))
            .OrderByDescending(g=>g.Sum(l=>l.Text.Length)).Select(g=>g.Key).FirstOrDefault();
        var outline=new Outline(doc,bodySize);
        var notes=new List<string>();
        int pageIndex=-1,previousNotePage=-2;
        var repeat=new Dictionary<string,int>();
        foreach(var page in doc.Pages.Where(p=>p.Count>=5)){
            foreach(var key in new[]{Key(page.First()),Key(page.Last())}.Distinct()){
                if(key.Length>2&&key.Length<90){int n;repeat.TryGetValue(key,out n);repeat[key]=n+1;}
            }
        }
        var result=new StringBuilder();Line prev=null;bool lastShort=false;
        foreach(var raw in doc.Pages){
            pageIndex++;
            var rows=raw.Where((r,i)=>{
                if(!headers||i!=0&&i!=raw.Count-1||Heading(r.Text.Trim()))return true;
                int n;
                bool repeated=raw.Count>=5&&repeat.TryGetValue(Key(r),out n)&&n>=Math.Max(2,doc.Pages.Count/3);
                if(options!=null && options.Chapters && r.Size>bodySize*1.1 && bodySize>0)return true;
                if(IsPageNumber(raw,i,pageIndex)||repeated){doc.Removed++;return false;}
                return true;
            }).Select(l=>linked?l.Copy():l).ToList();
            if(moveNotes&&!keepLines){
                if(previousNotePage==pageIndex-1)ContinueNote(rows,notes,bodySize);
                int before=notes.Count;
                doc.References+=ExtractNotes(rows,notes,pageIndex+1,bodySize,linked);
                if(before<notes.Count)previousNotePage=pageIndex;
            }
            if(rows.Count==0)continue;
            double mid=(rows.Min(x=>x.X)+rows.Max(x=>x.End))*0.5;
            var groups=columns?new[]{rows.Where(r=>r.X<mid).ToList(),rows.Where(r=>r.X>=mid).ToList()}:new[]{rows};
            foreach(var lines in groups.Where(group=>group.Count>0)){
                double h=Math.Max(1,Median(lines.Select(l=>l.H),10));
                double left=lines.Min(l=>l.X),right=lines.Max(l=>l.End);
                var diffs=lines.Skip(1).Select((v,i)=>v.Y-lines[i].Y).Where(g=>g>h*0.7);
                double step=Median(diffs,h*1.35);
                bool first=true;
                for(int rowIndex=0;rowIndex<lines.Count;rowIndex++){
                    Line line=lines[rowIndex];
                    string s=line.Text.Trim().Replace("\u00ad","-");
                    if(s=="")continue;
                    // Some PDFs attach a page label to the first continuation
                    // or put it on a separate line inside a hyphenated word.
                    if(headers&&!keepLines&&prev!=null&&EndBreak.IsMatch(prev.Text)){
                        var label=NumberAndRemainder.Match(s);
                        if(label.Success && (first && (label.Groups[1].Value==pageIndex.ToString()||label.Groups[1].Value==(pageIndex+1).ToString()) || Regex.IsMatch(label.Groups[2].Value,@"^\p{Ll}{1,5}[,.;:!?»]")) && !Regex.IsMatch(prev.Text,@"(?:[A-ZА-ЯЁ]{2,}|Боинг)[-‐]$")){
                            s=label.Groups[2].Value;doc.Removed++;
                        }else if(Number.IsMatch(s) && rowIndex+1<lines.Count && Regex.IsMatch(lines[rowIndex+1].Text,@"^\s*\p{Ll}")){
                            doc.Removed++;continue;
                        }
                    }
                    if(headers&&hyphens&&!keepLines){
                        s=Regex.Replace(s,@"(\p{L}{2,})[-‐]\s+\d{1,3}\s+(\p{Ll}{1,6})(?=[,.;:!?»])",match=>{
                            doc.Joined++;doc.Removed++;
                            return match.Groups[1].Value+match.Groups[2].Value;
                        });
                    }
                    bool large=line.Size>0&&bodySize>0?line.Size>bodySize*1.22:line.H>h*1.32;
                    int level=options!=null&&options.Chapters&&!keepLines?outline.Level(line,s,bodySize,h):0;
                    if(level==0&&options!=null&&options.Chapters&&!keepLines&&rowIndex>0&&line.Bold&&line.Width>0&&
                       Math.Abs(line.X+line.End-line.Width)<line.Width*0.1&&line.Size>0&&line.Size>=bodySize*0.97&&s.Length<80&&
                       lines[rowIndex-1].Size>line.Size&&lines[rowIndex-1].Bold&&line.Y-lines[rowIndex-1].Y<line.Size*3)level=2;
                    bool title=level>0||Heading(s)||(large&&s.Length<100);
                    if(level>0){
                        s=outline.Mark(level,s,options.Number);
                        if(level==1)doc.Chapters++;else doc.Subchapters++;
                    }
                    bool newPara=title||Regex.IsMatch(s,@"^[—–•]\s")||lastShort
                        ||(line.X-left>h*0.92&&line.X<right-h*4)
                        ||(!first&&prev!=null&&line.Y-prev.Y>step*1.43);
                    if(result.Length>0){
                        bool join=!keepLines&&hyphens&&!title&&prev!=null&&EndBreak.IsMatch(prev.Text)&&Char.IsLower(s[0]);
                        if(keepLines)result.Append("\r\n\r\n");
                        else if(join){
                            if(!KeepDash(prev.Text,s))result.Length--;
                            doc.Joined++;
                        }
                        else if(!newPara||first&&!lastShort&&!title&&Char.IsLower(s[0]))result.Append(" ");
                        else result.Append("\r\n\r\n");
                    }
                    if(options!=null)MapEmphasis(line,s,result.Length,italicPositions);
                    result.Append(s);
                    lastShort=title||(line.End<right-Math.Max(h*2.7,(right-left)*0.14)&&Regex.IsMatch(s,@"[.!?:;»…)”]$"));
                    prev=line;first=false;
                }
            }
        }
        if(notes.Count>0){
            doc.Notes=notes.Count;
            var detached=new List<string>();
            var definitions=new List<string>();
            var markers=new HashSet<string>();
            if(linked)foreach(Match m in Reference.Matches(result.ToString()))markers.Add(m.Value);
            foreach(string note in notes){
                var prefix=Regex.Match(note,@"^С\. (\d+) · (.+)$");
                var label=Label.Match(prefix.Groups[2].Value);
                if(linked&&prefix.Success&&label.Success&&NoteLabel(label)!=""){
                    string tag=Tag(Int32.Parse(prefix.Groups[1].Value),NoteLabel(label));
                    if(markers.Remove(tag)){
                        definitions.Add(tag+": "+label.Groups[4].Value.Trim());doc.Linked++;continue;
                    }
                }
                detached.Add(note);
            }
            if(detached.Count>0)result.Append("\r\n\r\nПримечания\r\n\r\n").Append(String.Join("\r\n\r\n",detached));
            if(definitions.Count>0)result.Append("\r\n\r\n").Append(String.Join("\r\n\r\n",definitions));
        }
        string final=result.ToString();
        if(options!=null)StoreEmphasis(options,final,italicPositions);
        return final;
    }

    static void AddRun(XElement block,string value,int start,int end,int from,bool[] italic){
        if(italic==null||from<0){block.Add(value.Substring(start,end-start));return;}
        while(start<end){
            bool tilted=italic[from+start];
            int stop=start+1;
            while(stop<end && italic[from+stop]==tilted)stop++;
            string part=value.Substring(start,stop-start);
            if(tilted)block.Add(new XElement(block.Name.Namespace+"em",part));
            else block.Add(part);
            start=stop;
        }
    }

    // Standard EPUB 3 with UTF-8 XHTML, navigable section list and stored first member.
    public static void Write(string path,string title,string text,Options options=null){
        text=text.Replace("\r\n","\n");
        var italic=options!=null&&options.Formatted==text ? options.Italic:null;
        int nextOffset=0;
        var paragraphs=Regex.Split(text.Trim(),@"(?:\r?\n\s*)+").Where(s=>s.Trim().Length>0).ToArray();
        if(paragraphs.Length==0)throw new InvalidDataException("Нет текста для книги.");
        XNamespace op="http://www.idpf.org/2007/opf",dc="http://purl.org/dc/elements/1.1/",x="http://www.w3.org/1999/xhtml",ep="http://www.idpf.org/2007/ops";
        var manifest=new XElement(op+"manifest",new XElement(op+"item",new XAttribute("id","nav"),new XAttribute("properties","nav"),new XAttribute("href","nav.xhtml"),new XAttribute("media-type","application/xhtml+xml")));
        var spine=new XElement(op+"spine");var nav=new XElement(x+"ol");
        var identifier="urn:uuid:"+Guid.NewGuid();
        var data=new List<KeyValuePair<string,string>>();
        data.Add(new KeyValuePair<string,string>("mimetype","application/epub+zip"));
        data.Add(new KeyValuePair<string,string>("META-INF/container.xml","<container version=\"1.0\" xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\"><rootfiles><rootfile full-path=\"book.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles></container>"));
        bool rich=options!=null;
        var notes=new Dictionary<string,string>();
        if(rich&&options.NoteMode==0){
            var bodyLines=new List<string>();
            foreach(string line in paragraphs){
                var match=Reference.Match(line);
                if(match.Success&&match.Index==0&&line.Substring(match.Length).StartsWith(":")){
                    string value=line.Substring(match.Length+1).Trim();
                    if(value.Length==0||notes.ContainsKey(match.Value))
                        throw new InvalidDataException("Проверьте текст или повтор номера у сноски "+match.Value);
                    notes[match.Value]=match.Groups[2].Value+". "+value;
                }else bodyLines.Add(line);
            }
            paragraphs=bodyLines.ToArray();
        }
        if(paragraphs.Length==0)throw new InvalidDataException("Нет основного текста.");
        var used=new HashSet<string>();
        int n=0,pos=0,headingIndex=0;
        XElement parent=null;
        while(pos<paragraphs.Length){
            string id="part"+(++n),href=id+".xhtml";
            string caption=n==1?title:"Часть "+n;
            var body=new XElement(x+"body");int chars=0;
            if(rich)body.SetAttributeValue("data-inkmind","flow1");
            var asides=new Dictionary<string,XElement>();
            do{
                string p=paragraphs[pos++];chars+=p.Length;
                int raw=italic==null?-1:text.IndexOf(p,nextOffset,StringComparison.Ordinal);
                if(raw>=0)nextOffset=raw+p.Length;
                int level=rich?(p.StartsWith("# ")?1:p.StartsWith("## ")?2:0):(Heading(p)?1:0);
                if(level>0&&rich){
                    string original=p;
                    p=p.Substring(level+1).Trim();
                    if(raw>=0)raw+=original.IndexOf(p,level+1,StringComparison.Ordinal);
                }
                var block=new XElement(x+(level==1?"h1":level==2?"h2":"p"));
                if(level>0){
                    string target="h"+(++headingIndex);
                    block.SetAttributeValue("id",target);
                    bool center=rich&&options.Center;
                    if(center)block.SetAttributeValue("class","center");
                    block.SetAttributeValue("style",center?"text-align:center":"text-align:left");
                    string label=Reference.Replace(p,"");
                    var li=new XElement(x+"li",new XElement(x+"a",new XAttribute("href",href+"#"+target),label));
                    if(level==1||parent==null){nav.Add(li);if(level==1)parent=li;}
                    else {
                        if(parent.Element(x+"ol")==null)parent.Add(new XElement(x+"ol"));
                        parent.Element(x+"ol").Add(li);
                    }
                    if(body.IsEmpty)caption=label;
                }
                int at=0;
                if(rich&&options.NoteMode==0)foreach(Match m in Reference.Matches(p)){
                    string value;
                    if(!notes.TryGetValue(m.Value,out value))throw new InvalidDataException("Не найден текст сноски "+m.Value+". Верните примечание или уберите ссылку.");
                    string number=m.Groups[2].Value;
                    string target="fn-"+m.Groups[1].Value+"-"+number;
                    AddRun(block,p,at,m.Index,raw,italic);
                    block.Add(new XElement(x+"a",new XAttribute(ep+"type","noteref"),new XAttribute("href","#"+target),
                        new XElement(x+"sup",number)));
                    if(!asides.ContainsKey(target))asides[target]=new XElement(x+"aside",new XAttribute("id",target),new XAttribute(ep+"type","footnote"),value);
                    at=m.Index+m.Length;
                    used.Add(m.Value);
                }
                AddRun(block,p,at,p.Length,raw,italic);body.Add(block);
            }while(pos<paragraphs.Length&&chars<34000&&paragraphs[pos]!="Примечания"&&
                !(rich?paragraphs[pos].StartsWith("# ")&&body.Elements(x+"p").Any():Heading(paragraphs[pos])));
            body.Add(asides.Values);
            manifest.Add(new XElement(op+"item",new XAttribute("id",id),new XAttribute("href",href),new XAttribute("media-type","application/xhtml+xml")));
            spine.Add(new XElement(op+"itemref",new XAttribute("idref",id)));
            var page=new XElement(x+"html",new XAttribute(XNamespace.Xmlns+"epub",ep),new XElement(x+"head",new XElement(x+"title",caption)),body);
            data.Add(new KeyValuePair<string,string>(href,page.ToString(SaveOptions.DisableFormatting)));
        }
        if(used.Count!=notes.Count)throw new InvalidDataException("Верните ссылку в текст или удалите оставшееся примечание "+notes.Keys.First(k=>!used.Contains(k)));
        if(nav.IsEmpty)nav.Add(new XElement(x+"li",new XElement(x+"a",new XAttribute("href","part1.xhtml"),title)));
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
