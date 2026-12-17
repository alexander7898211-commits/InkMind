using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Text;
using System.Xml.Linq;

namespace InkMind {
// Text offsets stay stable when the font, paper or window width changes.
public sealed class FlowBook {
    public sealed class Block {
        public int Start,Length,Level;
        public bool Center;
        public List<CharacterRange> Italics;
    }
    public sealed class Reference {
        public int Start,Length;
        public string Note;
    }
    public readonly List<Block> Blocks=new List<Block>();
    public readonly List<Reference> Notes=new List<Reference>();

    internal static void Append(XElement body,StringBuilder text,FlowBook layout){
        var definitions=new Dictionary<string,string>();
        foreach(var e in body.Elements().Where(e=>e.Name.LocalName=="aside")){
            string id=(string)e.Attribute("id");
            if(id!=null && id.StartsWith("fn-"))definitions["#"+id]=e.Value.Trim();
        }
        foreach(var e in body.Elements().Where(e=>e.Name.LocalName!="aside")){
            string kind=e.Name.LocalName;
            var block=new Block{Start=text.Length,Level=kind=="h1"?1:kind=="h2"?2:0,Center=(string)e.Attribute("class")=="center"};
            foreach(var node in e.Nodes()){
                var plain=node as XText;
                if(plain!=null){text.Append(plain.Value);continue;}
                var el=node as XElement;
                if(el==null)continue;
                string note;
                string label=el.Value;
                if((el.Name.LocalName=="em"||el.Name.LocalName=="i")&&label.Length>0){
                    if(block.Italics==null)block.Italics=new List<CharacterRange>();
                    block.Italics.Add(new CharacterRange(text.Length,label.Length));
                }
                if(el.Name.LocalName=="a" && definitions.TryGetValue((string)el.Attribute("href")??"",out note)
                    && label.Length>0&&label.Length<=3&&label.All(c=>c>='0'&&c<='9')){
                    if(layout!=null)layout.Notes.Add(new Reference{Start=text.Length,Length=label.Length,Note=note});
                    foreach(char digit in label)text.Append("⁰¹²³⁴⁵⁶⁷⁸⁹"[digit-'0']);
                }else text.Append(label);
            }
            block.Length=text.Length-block.Start;
            if(block.Length==0)continue;
            if(layout!=null){
                if(layout.Blocks.Count>=250000)throw new InvalidDataException("Слишком много абзацев.");
                layout.Blocks.Add(block);
            }
            text.Append("\n\n");
        }
    }
}

internal sealed class FlowLayout:IDisposable {
    internal sealed class Row {
        public int Start,Count;
        public RectangleF Box;
        public FlowBook.Block Source;
    }
    internal sealed class Target {
        public RectangleF Box;
        public string Note;
    }
    internal readonly List<List<Row>> Pages=new List<List<Row>>();
    internal readonly List<Target> Targets=new List<Target>();
    readonly Font[] faces;
    readonly FlowBook book;
    readonly string text;
    readonly StringFormat style,center;
    readonly Rectangle area;
    readonly int gap;
    internal FlowLayout(FlowBook source,string content,Rectangle rect,Font font,StringFormat format,int extra=0){
        gap=extra;
        book=source;text=content;area=rect;style=format;
        center=(StringFormat)style.Clone();center.Alignment=StringAlignment.Center;
        faces=new[]{font,Sheet.FontOf(font.Name,(int)Math.Round(font.Size*1.36),true),Sheet.FontOf(font.Name,(int)Math.Round(font.Size*1.13),true)};
    }
    public void Dispose(){faces[1].Dispose();faces[2].Dispose();center.Dispose();}
    internal void Measure(Graphics g,List<int> starts){
        Pages.Clear();starts.Clear();
        var rows=new List<Row>();
        float top=area.Top;
        float line=faces[0].GetHeight(g);
        foreach(var block in book.Blocks){
            int start=block.Start,end=Math.Min(start+block.Length,text.Length);
            var font=faces[block.Level];
            if(rows.Count>0 && block.Level>0){
                top+=line*0.52f;
                float titleHeight=g.MeasureString(text.Substring(start,end-start),font,area.Width,style).Height;
                if((block.Level==1&&rows.Any(r=>r.Source.Level==0))||top+titleHeight+line*2>area.Bottom)top=area.Bottom;
            }
            bool styled=block.Italics!=null;
            while(start<end){
                if(area.Bottom-top<font.GetHeight(g)+1){
                    if(rows.Count==0)throw new InvalidOperationException("Увеличьте высоту окна.");
                    rows=new List<Row>();top=area.Top;
                }
                int fit,lines;
                // Extra leading is applied between baselines, without stretching glyphs.
                bool spaced=gap>0 && block.Level==0;
                float available=spaced||styled?(float)Math.Ceiling(font.GetHeight(g))+1:area.Bottom-top;
                var size=new SizeF(area.Width,available);
                var actual=g.MeasureString(text.Substring(start,Math.Min(spaced||styled?1024:12000,end-start)),font,size,block.Center?center:style,out fit,out lines);
                if((spaced||styled) && fit<=0 && text[start]=='\n')fit=1;
                if(fit<=0){
                    if(rows.Count==0)throw new InvalidOperationException("Увеличьте окно.");
                    top=area.Bottom;continue;
                }
                if(fit>1 && Char.IsHighSurrogate(text[start+fit-1]))fit--;
                if(rows.Count==0){starts.Add(start);Pages.Add(rows);}
                rows.Add(new Row{Start=start,Count=fit,Source=block,
                    Box=new RectangleF(area.Left,top,area.Width,Math.Min(size.Height,(float)Math.Ceiling(actual.Height)+1))});
                start+=fit;top+=spaced?line+gap:actual.Height;
                while(start<end&&text[start]==' ')start++;
                if(start<end&&!styled&&!spaced)top=area.Bottom;
            }
            top+=line*(block.Level==1?0.65f:0.45f);
        }
    }
    // Each emphasized row is one measured line. Keep original character positions
    // for the plain runs, clickable note targets and the reader's saved offsets.
    static void DrawBody(Graphics g,Row row,string value,Font font,Brush brush,StringFormat format){
        var ranges=row.Source.Italics;
        if(ranges==null){g.DrawString(value,font,brush,row.Box,format);return;}
        int lo=0,hi=ranges.Count;
        while(lo<hi){
            int mid=(lo+hi)/2;
            if(ranges[mid].First+ranges[mid].Length<=row.Start)lo=mid+1;else hi=mid;
        }
        var state=g.Save();
        try{
            for(int i=lo;i<ranges.Count&&ranges[i].First<row.Start+row.Count;i++){
                var run=ranges[i];
                int start=Math.Max(0,run.First-row.Start);
                int stop=Math.Min(row.Count,run.First+run.Length-row.Start);
                if(start>=stop)continue;
                using(var locate=(StringFormat)format.Clone()){
                    locate.SetMeasurableCharacterRanges(new[]{new CharacterRange(start,stop-start)});
                    using(var region=g.MeasureCharacterRanges(value,font,row.Box,locate)[0]){
                        var box=region.GetBounds(g);
                        if(box.IsEmpty)continue;
                        var before=g.Save();
                        try{
                            string part=value.Substring(start,stop-start);
                            using(var face=new Font(font,font.Style|FontStyle.Italic))
                            using(var inline=new StringFormat(StringFormat.GenericTypographic){FormatFlags=StringFormatFlags.MeasureTrailingSpaces|StringFormatFlags.NoWrap}){
                                float width=g.MeasureString(part,face,32000,inline).Width;
                                g.TranslateTransform(box.Left,box.Top);
                                g.ScaleTransform(box.Width/Math.Max(1f,width),1);
                                g.DrawString(part,face,brush,0,0,inline);
                            }
                        }finally{g.Restore(before);}
                        g.ExcludeClip(region);
                    }
                }
            }
            g.DrawString(value,font,brush,row.Box,format);
        }finally{g.Restore(state);}
    }
    internal void Paint(Graphics g,int index,Color ink,Color accent){
        Targets.Clear();
        if(index<0||index>=Pages.Count)return;
        int lo=0,hi=book.Notes.Count;
        int offset=Pages[index][0].Start;
        while(lo<hi){int mid=(lo+hi)/2;if(book.Notes[mid].Start<offset)lo=mid+1;else hi=mid;}
        using(var brush=new SolidBrush(ink))
        using(var linkInk=new SolidBrush(accent))
        using(var pen=new Pen(accent,1.3f)){
            foreach(var row in Pages[index]){
                string value=text.Substring(row.Start,row.Count);
                var font=faces[row.Source.Level];
                var format=row.Source.Center?center:style;
                if(lo>=book.Notes.Count || book.Notes[lo].Start>=row.Start+row.Count){
                    DrawBody(g,row,value,font,brush,format);
                    continue;
                }
                // Use identical paragraph geometry for the two colors, including kerning and wraps.
                using(var links=new Region()){
                    links.MakeEmpty();
                    int first=Targets.Count;
                    while(lo<book.Notes.Count && book.Notes[lo].Start<row.Start+row.Count){
                        var reference=book.Notes[lo++];
                        int start=reference.Start-row.Start;
                        if(start<0)continue;
                        using(var locate=(StringFormat)format.Clone()){
                            locate.SetMeasurableCharacterRanges(new[]{new CharacterRange(start,Math.Min(reference.Length,value.Length-start))});
                            using(var region=g.MeasureCharacterRanges(value,font,row.Box,locate)[0]){
                                var box=region.GetBounds(g);
                                if(box.IsEmpty)continue;
                                links.Union(region);
                                box.Inflate(4,1);
                                Targets.Add(new Target{Box=box,Note=reference.Note});
                            }
                        }
                    }
                    var state=g.Save();
                    try{
                        g.ExcludeClip(links);
                        DrawBody(g,row,value,font,brush,format);
                    }finally{g.Restore(state);}
                    state=g.Save();
                    try{
                        g.SetClip(links,System.Drawing.Drawing2D.CombineMode.Intersect);
                        g.DrawString(value,font,linkInk,row.Box,format);
                    }finally{g.Restore(state);}
                    for(int i=first;i<Targets.Count;i++){
                        var box=Targets[i].Box;
                        float y=box.Top+1+(box.Height-2)*0.68f;
                        g.DrawLine(pen,box.Left+4,y,box.Right-4,y);
                    }
                }
            }
        }
    }
    internal string Hit(Point point){
        var match=Targets.Where(t=>t.Box.Contains(point)).OrderBy(t=>Math.Abs(t.Box.Left+t.Box.Width/2-point.X)).FirstOrDefault();
        return match==null?null:match.Note;
    }
}
}
