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
    static void Check(bool ok,[System.Runtime.CompilerServices.CallerLineNumber]int line=0){if(!ok)throw new InvalidDataException("Home test failed at line "+line);}
    static Dictionary<string,object> Read(SslStream s){return Disk.Json().Deserialize<Dictionary<string,object>>(Encoding.UTF8.GetString(HomeServer.Read(s,2000000)));}
    static byte[] pin;
    static void Call(string code,string method,Item book,Action<SslStream> check,string proof=null){
        using(var client=new TcpClient("127.0.0.1",HomeServer.Port))
        using(var stream=new SslStream(client.GetStream(),false,(sender,cert,chain,error)=>{
            using(var sha=SHA256.Create())return sha.ComputeHash(cert.GetRawCertData()).SequenceEqual(pin);
        })){
            stream.AuthenticateAsClient("InkMind",null,SslProtocols.Tls12,false);
            HomeServer.Reply(stream,new {key=code,action=method,book=book,proof=proof});check(stream);
        }
    }
    static byte[] Bytes(int n){return Enumerable.Repeat((byte)n,32).ToArray();}
    static string Pair(HomeServer server,bool approve,bool wrong){
        byte[] salt=Bytes(2);
        var seed=Encoding.UTF8.GetBytes("InkMind2").Concat(pin).Concat(salt).ToArray();
        string proof;
        using(var sha=SHA256.Create())proof=Convert.ToBase64String(sha.ComputeHash(seed));
        var answer=new System.Threading.Tasks.TaskCompletionSource<Approval>();
        server.OnRequest=request=>answer.SetResult(request);
        string key=null;
        Call("","pair",null,s=>{
            var first=Read(s);Check((bool)first["ok"]&&!first.ContainsKey("access"));
            var challenge=Convert.FromBase64String((string)first["challenge"]);Check(challenge.Length==32);
            HomeServer.Reply(s,new {key="",action="confirm",proof=Convert.ToBase64String(wrong?Bytes(3):salt)});
            if(!wrong){
                Check(answer.Task.Wait(3000));var request=answer.Task.Result;
                Check(request.Active&&request.Digits==HomeServer.Compare(pin,proof,salt,challenge));
                Call("","pair",null,blocked=>Check((string)Read(blocked)["reason"]=="busy"),proof);
                Call("","list",null,blocked=>Check(!(bool)Read(blocked)["ok"]));
                request.Decide(approve);
            }
            var last=Read(s);Check((bool)last["ok"]==approve);
            if(approve)key=(string)last["access"];else Check(!last.ContainsKey("access"));
            if(wrong)Check(!answer.Task.IsCompleted);
        },proof);
        return key;
    }
    static void StopDuringApproval(HomeServer server){
        byte[] salt=Bytes(9);string proof;
        using(var sha=SHA256.Create())proof=Convert.ToBase64String(sha.ComputeHash(
            Encoding.UTF8.GetBytes("InkMind2").Concat(pin).Concat(salt).ToArray()));
        var pending=new System.Threading.Tasks.TaskCompletionSource<Approval>();
        server.OnRequest=r=>pending.SetResult(r);
        Call("","pair",null,s=>{
            Check((bool)Read(s)["ok"]);
            HomeServer.Reply(s,new {key="",action="confirm",proof=Convert.ToBase64String(salt)});
            Check(pending.Task.Wait(3000)&&pending.Task.Result.Active);
            server.Stop();
            Check(!pending.Task.Result.Active);
            pending.Task.Result.Decide(true);
            // The peer can observe a rejection frame or a closed socket.
            Dictionary<string,object> reply=null;
            try{reply=Read(s);}catch(IOException){}
            if(reply!=null)Check(!(bool)reply["ok"]&&!reply.ContainsKey("access"));
        },proof);
    }
    static void Main(){
        const string expected="Y3zxW35hGSHPfpqbXpktjS1mgV8Qwv8NnyfSckvHm18=";
        Check(HomeServer.Compare(Bytes(1),expected,Bytes(2),Bytes(3))=="236981");
        Check(HomeServer.Compare(Bytes(1),expected,Bytes(4),Bytes(3))==null);
        Check(Bonjour.Metadata(IPAddress.Parse("192.168.10.2"),Bytes(1)).SequenceEqual(new[]{"2","192.168.10.2",Convert.ToBase64String(Bytes(1)).TrimEnd('=')}));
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
                pin=server.Pin;
                Pair(server,false,true);
                string code=Pair(server,true,false);
                Check(Convert.FromBase64String(code).Length==32);
                StopDuringApproval(server);
                server.Start(IPAddress.Loopback);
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
                server.Stop();server.Start(IPAddress.Loopback);Check(server.Pin.SequenceEqual(pin));
                Call(code,"list",null,s=>Check((bool)Read(s)["ok"]));
                using(var reopened=new HomeServer(new Library(dir))){
                    server.Stop();
                    reopened.Start(IPAddress.Loopback);
                    Check(reopened.Pin.SequenceEqual(pin));
                    Call(code,"list",null,s=>Check((bool)Read(s)["ok"]));
                    Pair(reopened,false,false);
                }
                server.Rotate();server.Start(IPAddress.Loopback);Check(server.Pin.SequenceEqual(pin));
                Call(code,"list",null,s=>Check(!(bool)Read(s)["ok"]));
            }
            Console.WriteLine("OK profiles, TLS, Wi-Fi pairing, busy, invalid proof, approval, rejection, cancellation, restart, catalog privacy, GET, PUT, collision, duplicate, revoked access.");
        }finally{if(Directory.Exists(dir))Directory.Delete(dir,true);}
    }
}
