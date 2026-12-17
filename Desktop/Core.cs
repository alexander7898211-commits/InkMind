using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Text;
using System.Text.RegularExpressions;
using System.Security.Cryptography;
using System.Web.Script.Serialization;

namespace InkMind {
public sealed class Item {
    public string name,hash;
    public long size;
}
public sealed class Mark {
    public int Position;
    public string Text;
    public bool Flag;
    public override string ToString(){return (Flag?"⚑ ":"")+Text;}
}
public sealed class Place {
    public int Position,Total;
    public List<Mark> Marks=new List<Mark>();
    public bool Favorite;
    public DateTime Last;
}
public sealed class PagePreset {
    public string Name,Face;
    public int Size,Gap,Margin;
    public int Theme=-1;
    public bool Matches(PagePreset active){
        return Face==active.Face && Size==active.Size && Gap==active.Gap && Margin==active.Margin && (Theme<0||Theme==active.Theme);
    }
}
public sealed class Profile {
    public List<PagePreset> Presets=new List<PagePreset>();
    public int Gap,Margin;
    public string Name="Читатель";
    public int Size=22;
    public string Face="Georgia";
    public int Theme=0,DayTheme=0;
    public Dictionary<string,Place> Places=new Dictionary<string,Place>();
    public Place At(Item item){
        Place state;
        if(!Places.TryGetValue(item.hash,out state)){state=new Place();Places[item.hash]=state;}
        return state;
    }
}
public sealed class Preferences {
    public string RememberNetwork="";
    public Reflow.Options Conversion=new Reflow.Options();
    public int Who;
    public bool Tiles=true;
    public int Order;
    public string Adapter="";
    public Profile[] People={new Profile{Name="Александр"},new Profile{Name="Второй читатель"}};
    public Dictionary<string,string> Titles=new Dictionary<string,string>();
    public Dictionary<string,string> Authors=new Dictionary<string,string>();
    public Dictionary<string,string> Folders=new Dictionary<string,string>();
    public string Title(Item book){string value;return Titles.TryGetValue(book.hash,out value) ? value : Path.GetFileNameWithoutExtension(book.name);}
    public string Author(Item book){string value;return Authors.TryGetValue(book.hash,out value)?value:"";}
    public string Folder(Item book){string value;return Folders.TryGetValue(book.hash,out value)?value:"";}
}
public static class Disk {
    public static JavaScriptSerializer Json(){return new JavaScriptSerializer {MaxJsonLength=4194304,RecursionLimit=20};}
    public static string Sum(byte[] b){return BitConverter.ToString(b).Replace("-","").ToLowerInvariant();}
    public static string Hash(string path){
        using(var sha=SHA256.Create()) using(var stream=File.OpenRead(path))return Sum(sha.ComputeHash(stream));
    }
    public static void Atomic(string path,byte[] bytes){
        string temp=path+"."+Guid.NewGuid().ToString("N")+".tmp";
        try{
            File.WriteAllBytes(temp,bytes);
            if(File.Exists(path))File.Replace(temp,path,path+".bak");else File.Move(temp,path);
        }finally{if(File.Exists(temp))File.Delete(temp);}
    }
    public static void Copy(Stream from, Stream to,long count){
        byte[] buffer=new byte[65536];
        while(count>0){int read=from.Read(buffer,0,(int)Math.Min(count,buffer.Length));if(read<1)throw new EndOfStreamException();to.Write(buffer,0,read);count-=read;}
    }
}

public sealed class Library {
    public readonly string Root,Books,Cache;
    public Preferences Settings;
    public event Action Changed;
    public static readonly string[] Types="epub txt fb2 pdf md markdown docx rtf html htm csv tsv log odt pptx xlsx jpg jpeg heic heif png tif tiff bmp webp gif".Split(' ');
    readonly object gate=new object();
    class Memo {public string Hash;public long Length,Stamp;}
    readonly Dictionary<string,Memo> memo=new Dictionary<string,Memo>(StringComparer.OrdinalIgnoreCase);
    public Library(string root){
        Root=root;
        Directory.CreateDirectory(root);
        Books=Directory.CreateDirectory(Path.Combine(root,"Books")).FullName;
        Cache=Directory.CreateDirectory(Path.Combine(root,"Covers")).FullName;
        string config=Path.Combine(root,"Readers.json");
        Settings=File.Exists(config)?Disk.Json().Deserialize<Preferences>(File.ReadAllText(config)):new Preferences();
        if(Settings==null||Settings.People==null||Settings.People.Length!=2)throw new InvalidDataException("Проверьте Readers.json и его резервную копию.");
    }
    public void Save(){Disk.Atomic(Path.Combine(Root,"Readers.json"),Encoding.UTF8.GetBytes(Disk.Json().Serialize(Settings)));}
    public string PathOf(Item item){if(!Valid(item.name,item.size))throw new InvalidDataException();return Path.Combine(Books,item.name);}
    public static string Format(string name){return Path.GetExtension(name).TrimStart('.').ToLowerInvariant();}
    public static bool Valid(string name,long length){
        if(String.IsNullOrWhiteSpace(name)||name.StartsWith(".")||name.EndsWith(" ")||name.IndexOfAny(Path.GetInvalidFileNameChars())>=0||Encoding.UTF8.GetByteCount(name)>250||Regex.IsMatch(name,@"^(CON|PRN|AUX|NUL|COM\d|LPT\d)\s*\.",RegexOptions.IgnoreCase))return false;
        string type=Format(name);
        return Types.Contains(type)&&length>0&&length<=(type=="pdf"?150:type=="epub"?64:16)*1024L*1024L;
    }
    public List<Item> List(){
        lock(gate){
            var list=new List<Item>();
            var known=new HashSet<string>();
            foreach(string path in Directory.EnumerateFiles(Books)){
                try{
                    var f=new FileInfo(path);
                    if((f.Attributes&(FileAttributes.Hidden|FileAttributes.ReparsePoint|FileAttributes.System))!=0 || !Valid(f.Name,f.Length))continue;
                    Memo m;
                    if(!memo.TryGetValue(path,out m)||m.Length!=f.Length||m.Stamp!=f.LastWriteTimeUtc.Ticks){
                        m=new Memo{Hash=Disk.Hash(path),Length=f.Length,Stamp=f.LastWriteTimeUtc.Ticks};memo[path]=m;
                    }
                    if(known.Add(m.Hash))list.Add(new Item{name=f.Name,size=f.Length,hash=m.Hash});
                }catch(IOException){}catch(UnauthorizedAccessException){}
            }
            return list.OrderBy(x=>x.name).ToList();
        }
    }
    public Item Add(string path){
        using(var file=File.OpenRead(path)){
            return Store(Path.GetFileName(path),file.Length,null,file);
        }
    }
    public Item Store(string name,long size,string expected,Stream input){
        if(!Valid(name,size))throw new InvalidDataException("Неподдерживаемый тип, размер или имя файла.");
        string tmp=Path.Combine(Root,Guid.NewGuid().ToString("N")+".part");
        try{
            using(var target=new FileStream(tmp,FileMode.CreateNew,FileAccess.Write,FileShare.None)){Disk.Copy(input,target,size);target.Flush(true);}
            string hash=Disk.Hash(tmp);
            if(expected!=null&&hash!=expected)throw new InvalidDataException("Неполная передача книги.");
            Item added;
            lock(gate){
                var old=List().FirstOrDefault(x=>x.hash==hash);
                if(old!=null)return old;
                var file=name;
                int n=2;
                while(File.Exists(Path.Combine(Books,file))||Directory.Exists(Path.Combine(Books,file))){
                    file=Path.GetFileNameWithoutExtension(name)+" ("+(n++)+")"+Path.GetExtension(name);
                }
                if(!Valid(file,size))throw new InvalidDataException("Сократите имя файла.");
                string dest=Path.Combine(Books,file);
                File.Move(tmp,dest);
                added=new Item{name=file,hash=hash,size=size};
                memo[dest]=new Memo{Hash=hash,Length=size,Stamp=File.GetLastWriteTimeUtc(dest).Ticks};
            }
            var changed=Changed;if(changed!=null)changed();
            return added;
        }finally{if(File.Exists(tmp))File.Delete(tmp);}
    }
    public void Archive(Item item){
        lock(gate){
            string path=PathOf(item);
            if(Disk.Hash(path)!=item.hash)throw new IOException("Сначала обновите библиотеку.");
            string archive=Directory.CreateDirectory(Path.Combine(Root,"Archive",DateTime.Now.ToString("yyyyMMdd-HHmmssfff"))).FullName;
            File.Move(path,Path.Combine(archive,item.name));memo.Remove(path);
        }
    }
}
}
