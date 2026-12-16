using System;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Text;
using System.Security.Cryptography;
using System.Security.Authentication;
using System.Collections.Generic;
using InkMind;

class HomeTest {
    static void Check(bool ok){if(!ok)throw new InvalidDataException("Test failed.");}
    static Dictionary<string,object> Read(SslStream s){return Disk.Json().Deserialize<Dictionary<string,object>>(Encoding.UTF8.GetString(HomeServer.Read(s,2000000)));}
    static void Call(string code,string method,Item book,Action<SslStream> check){
        var config=code.Split('|');
        using(var client=new TcpClient("127.0.0.1",HomeServer.Port))
        using(var stream=new SslStream(client.GetStream(),false,(sender,cert,chain,error)=>{
            using(var sha=SHA256.Create())return Convert.ToBase64String(sha.ComputeHash(cert.GetRawCertData()))==config[2];
        })){
            stream.AuthenticateAsClient("InkMind",null,SslProtocols.Tls12,false);
            HomeServer.Reply(stream,new {key=config[3],action=method,book=book});check(stream);
        }
    }
    static void Main(){
        string dir=Path.Combine(Path.GetTempPath(),Guid.NewGuid().ToString("N"));
        try{
            var lib=new Library(dir);
            var data=Encoding.UTF8.GetBytes(String.Concat(Enumerable.Repeat("Библиотека\n",17000)));
            var first=lib.Store("Дом.txt",data.Length,null,new MemoryStream(data));
            var state=lib.Settings.People[0].At(first);
            state.Position=918;state.Marks.Add(new Mark{Text="Личный текст"});
            Check(lib.Settings.People[1].At(first).Position==0);
            lib.Save();Check(new Library(dir).Settings.People[0].At(first).Marks.Count==1);
            using(var server=new HomeServer(lib)){
                server.Start(IPAddress.Loopback);
                var code=server.QR;
                using(var qr=server.Picture())Check(qr.Width>100);
                Call(code+"x","list",null,s=>Check(!(bool)Read(s)["ok"]));
                Call(code,"list",null,s=>{var json=Encoding.UTF8.GetString(HomeServer.Read(s,2000000));Check(json.Contains(first.hash)&&!json.Contains("Личный текст")&&!json.Contains("Readers"));});
                Call(code,"get",first,s=>{Check((bool)Read(s)["ok"]);using(var result=new MemoryStream()){Disk.Copy(s,result,data.Length);Check(result.ToArray().SequenceEqual(data));}});
                var input=Encoding.UTF8.GetBytes("Другое издание");string hash;
                using(var sha=SHA256.Create())hash=Disk.Sum(sha.ComputeHash(input));
                var second=new Item{name=first.name,hash=hash,size=input.Length};
                Call(code,"put",second,s=>{Check((bool)Read(s)["ready"]);s.Write(input,0,input.Length);s.Flush();Check((bool)Read(s)["ok"]);});
                Check(lib.List().Count==2);
                Call(code,"put",second,s=>Check(!(bool)Read(s)["ready"]));
                Check(lib.List().Count==2);
                server.Stop();server.Start(IPAddress.Loopback);Check(server.QR==code);
                server.Rotate();server.Start(IPAddress.Loopback);Check(server.QR!=code);
                Call(code,"list",null,s=>Check(!(bool)Read(s)["ok"]));
            }
            Console.WriteLine("OK profiles, TLS pairing, QR, catalog privacy, GET, PUT, collision, duplicate, revoked access.");
        }finally{if(Directory.Exists(dir))Directory.Delete(dir,true);}
    }
}
