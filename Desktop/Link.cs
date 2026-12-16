using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Net;
using System.Net.Sockets;
using System.Net.Security;
using System.Net.NetworkInformation;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Drawing;
using QRCoder;

namespace InkMind {
public sealed class Address {
    public IPAddress IP;
    public string Name;
    public override string ToString(){return Name+"   ·   "+IP;}
    public static bool Private(IPAddress ip){
        byte[] n=ip.GetAddressBytes();
        return n.Length==4&&(n[0]==10||(n[0]==172&&n[1]>=16&&n[1]<32)||(n[0]==192&&n[1]==168));
    }
    public static List<Address> Local(){
        var values=new List<Address>();
        foreach(var net in NetworkInterface.GetAllNetworkInterfaces().Where(n=>n.OperationalStatus==OperationalStatus.Up && (n.NetworkInterfaceType==NetworkInterfaceType.Wireless80211||n.NetworkInterfaceType==NetworkInterfaceType.Ethernet))){
            foreach(var addr in net.GetIPProperties().UnicastAddresses.Where(a=>Private(a.Address))){
                values.Add(new Address{IP=addr.Address,Name=net.Name});
            }
        }
        return values;
    }
}
public sealed class HomeServer : IDisposable {
    public const int Port=43821;
    readonly Library lib;
    X509Certificate2 certificate;
    TcpListener server;
    readonly HashSet<TcpClient> peers=new HashSet<TcpClient>();
    string token;
    public string QR {get;private set;}
    public bool Running{get{return server!=null;}}
    public HomeServer(Library library){lib=library;}
    static byte[] RandomKey(){var bytes=new byte[32];using(var rng=RandomNumberGenerator.Create())rng.GetBytes(bytes);return bytes;}
    static byte[] Protect(byte[] bytes){return ProtectedData.Protect(bytes,null,DataProtectionScope.CurrentUser);}
    static byte[] ReadKey(string path){return ProtectedData.Unprotect(File.ReadAllBytes(path),null,DataProtectionScope.CurrentUser);}
    public void Rotate(){
        Stop();Disk.Atomic(Path.Combine(lib.Root,"Pairing.bin"),Protect(RandomKey()));
    }
    void Identity(){
        string path=Path.Combine(lib.Root,"LocalCertificate.bin");
        if(certificate==null) {
            if(!File.Exists(path)){
                using(var rsa=new RSACng(2048)){
                    var request=new CertificateRequest("CN=InkMind Home",rsa,HashAlgorithmName.SHA256,RSASignaturePadding.Pkcs1);
                    request.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.DigitalSignature|X509KeyUsageFlags.KeyEncipherment,true));
                    request.CertificateExtensions.Add(new X509EnhancedKeyUsageExtension(new OidCollection{new Oid("1.3.6.1.5.5.7.3.1")},false));
                    using(var cert=request.CreateSelfSigned(DateTimeOffset.Now.AddDays(-1),DateTimeOffset.Now.AddYears(5))){
                        Disk.Atomic(path,Protect(cert.Export(X509ContentType.Pfx,"")));
                    }
                }
            }
            certificate=new X509Certificate2(ReadKey(path),"",X509KeyStorageFlags.UserKeySet);
        }
        string secret=Path.Combine(lib.Root,"Pairing.bin");
        if(!File.Exists(secret))Disk.Atomic(secret,Protect(RandomKey()));
        token=Convert.ToBase64String(ReadKey(secret));
    }
    public void Start(IPAddress ip){
        if(!Address.Private(ip)&&!IPAddress.IsLoopback(ip))throw new InvalidOperationException("Выберите домашнюю сеть.");
        Stop();Identity();
        var listener=new TcpListener(ip,Port);
        listener.ExclusiveAddressUse=true;
        listener.Start(8);
        server=listener;
        using(var sha=SHA256.Create())QR="InkMind1|"+ip+"|"+Convert.ToBase64String(sha.ComputeHash(certificate.RawData))+"|"+token;
        var secret=token;
        Task.Run(()=>Accept(listener,secret));
    }
    public Bitmap Picture(){
        using(var generator=new QRCodeGenerator())
        using(var code=generator.CreateQrCode(QR,QRCodeGenerator.ECCLevel.M))
        using(var graphic=new QRCode(code))return graphic.GetGraphic(6);
    }
    async Task Accept(TcpListener active,string secret){
        while(active==server){
            try{
                var peer=await active.AcceptTcpClientAsync().ConfigureAwait(false);
                var ip=((IPEndPoint)peer.Client.RemoteEndPoint).Address;
                lock(peers){
                    if(active!=server||peers.Count>=6||(!Address.Private(ip)&&!IPAddress.IsLoopback(ip))){peer.Close();continue;}
                    peers.Add(peer);
                }
                ThreadPool.QueueUserWorkItem(delegate{
                    try{Serve(peer,secret);}
                    catch(Exception){}
                    finally{lock(peers){peers.Remove(peer);}peer.Close();}
                });
            }catch(ObjectDisposedException){return;}catch(SocketException){if(active!=server)return;Thread.Sleep(250);}
        }
    }
    public static byte[] Read(Stream stream,int max){
        var b=new byte[4];
        for(int i=0;i<4;i++){int next=stream.ReadByte();if(next<0)throw new EndOfStreamException();b[i]=(byte)next;}
        int n=(b[0]<<24)|(b[1]<<16)|(b[2]<<8)|b[3];
        if(n<1||n>max)throw new InvalidDataException();
        using(var target=new MemoryStream()){Disk.Copy(stream,target,n);return target.ToArray();}
    }
    public static void Reply(Stream stream,object data){
        byte[] b=Encoding.UTF8.GetBytes(Disk.Json().Serialize(data));
        byte[] length=BitConverter.GetBytes(IPAddress.HostToNetworkOrder(b.Length));
        stream.Write(length,0,4);stream.Write(b,0,b.Length);stream.Flush();
    }
    public class Header {public string key{get;set;}public string action{get;set;}public Item book{get;set;}}
    static bool Authorized(string key,string actual){
        if(key==null||key.Length!=actual.Length)return false;
        int diff=0;for(int i=0;i<actual.Length;i++)diff|=key[i]^actual[i];return diff==0;
    }
    void Serve(TcpClient peer,string key){
        peer.NoDelay=true;
        peer.ReceiveTimeout=30000;peer.SendTimeout=30000;
        using(var stream=new SslStream(peer.GetStream(),false)){
            stream.AuthenticateAsServer(certificate,false,SslProtocols.Tls12,false);
            var header=Disk.Json().Deserialize<Header>(Encoding.UTF8.GetString(Read(stream,4096)));
            if(header==null||!Authorized(header.key,key)){Reply(stream,new {ok=false});return;}
            var books=lib.List();
            if(header.action=="list"){Reply(stream,new {ok=true,books=books});return;}
            Item book=header.book;
            if(book==null||!Library.Valid(book.name,book.size)||book.hash==null||!System.Text.RegularExpressions.Regex.IsMatch(book.hash,"^[a-f0-9]{64}$")){
                Reply(stream,new {ok=false});return;
            }
            Item found=books.FirstOrDefault(b=>b.hash==book.hash&&b.size==book.size);
            if(header.action=="get"&&found!=null){
                using(var file=File.OpenRead(lib.PathOf(found))){
                    Reply(stream,new {ok=true});
                    Disk.Copy(file,stream,found.size);stream.Flush();
                }
            }else if(header.action=="put"){
                if(found!=null){Reply(stream,new {ok=true,ready=false});return;}
                Reply(stream,new {ok=true,ready=true});
                try{lib.Store(book.name,book.size,book.hash,stream);}
                catch(Exception){Reply(stream,new {ok=false});return;}
                Reply(stream,new {ok=true});
            }else Reply(stream,new {ok=false});
        }
    }
    public void Stop(){
        lock(peers){
            var active=server;server=null;QR=null;
            if(active!=null)active.Stop();
            foreach(var client in peers)client.Close();
        }
    }
    public void Dispose(){Stop();if(certificate!=null)certificate.Dispose();}
}
}
