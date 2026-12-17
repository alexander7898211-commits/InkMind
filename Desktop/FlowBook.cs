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
    internal FlowLayout(FlowBook source,string content,Rectangle rect,Font font,StringFormat format){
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
            while(start<end){
                if(area.Bottom-top<font.GetHeight(g)+1){
                    if(rows.Count==0)throw new InvalidOperationException("Увеличьте высоту окна.");
                    rows=new List<Row>();top=area.Top;
                }
                int fit,lines;
                var size=new SizeF(area.Width,area.Bottom-top);
                var actual=g.MeasureString(text.Substring(start,Math.Min(12000,end-start)),font,size,block.Center?center:style,out fit,out lines);
                if(fit<=0){
                    if(rows.Count==0)throw new InvalidOperationException("Увеличьте окно.");
                    top=area.Bottom;continue;
                }
                if(fit>1 && Char.IsHighSurrogate(text[start+fit-1]))fit--;
                if(rows.Count==0){starts.Add(start);Pages.Add(rows);}
                rows.Add(new Row{Start=start,Count=fit,Source=block,
                    Box=new RectangleF(area.Left,top,area.Width,Math.Min(size.Height,(float)Math.Ceiling(actual.Height)+1))});
                start+=fit;top+=actual.Height;
                while(start<end&&text[start]==' ')start++;
                if(start<end)top=area.Bottom;
            }
            top+=line*(block.Level==1?0.65f:0.45f);
        }
    }
    internal void Paint(Graphics g,int index,Color ink,Color accent){
        Targets.Clear();
        if(index<0||index>=Pages.Count)return;
        int lo=0,hi=book.Notes.Count;
        int offset=Pages[index][0].Start;
        while(lo<hi){int mid=(lo+hi)/2;if(book.Notes[mid].Start<offset)lo=mid+1;else hi=mid;}
        using(var brush=new SolidBrush(ink))
        using(var pen=new Pen(accent,1.3f)){
            foreach(var row in Pages[index]){
                string value=text.Substring(row.Start,row.Count);
                var font=faces[row.Source.Level];
                var format=row.Source.Center?center:style;
                g.DrawString(value,font,brush,row.Box,format);
                while(lo<book.Notes.Count && book.Notes[lo].Start<row.Start+row.Count){
                    var reference=book.Notes[lo++];
                    int start=reference.Start-row.Start;
                    if(start<0)continue;
                    using(var locate=(StringFormat)format.Clone()){
                        locate.SetMeasurableCharacterRanges(new[]{new CharacterRange(start,Math.Min(reference.Length,value.Length-start))});
                        using(var region=g.MeasureCharacterRanges(value,font,row.Box,locate)[0]){
                            var box=region.GetBounds(g);
                            if(box.IsEmpty)continue;
                            float y=box.Top+box.Height*0.68f;
                            g.DrawLine(pen,box.Left,y,box.Right,y);
                            box.Inflate(4,1);
                            Targets.Add(new Target{Box=box,Note=reference.Note});
                        }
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
