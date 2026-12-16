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
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Globalization;

namespace InkMind {
public sealed class Address {
    public IPAddress IP;
    public string Name,Network="";
    public int Index;
    public string Profile="";
    // The network list manager's GUID returns cannot be read with IDispatch.Invoke.
    [ComImport,Guid("DCB00005-570F-4A9B-8D69-199FDBA5723B"),InterfaceType(ComInterfaceType.InterfaceIsDual)]
    interface IConnection {
        INetwork GetNetwork();
        [return:MarshalAs(UnmanagedType.VariantBool)] bool Online();
        [return:MarshalAs(UnmanagedType.VariantBool)] bool Connected();
        int GetConnectivity();
        Guid GetConnectionId();
        Guid GetAdapterId();
    }
    [ComImport,Guid("DCB00002-570F-4A9B-8D69-199FDBA5723B"),InterfaceType(ComInterfaceType.InterfaceIsDual)]
    interface INetwork {
        [return:MarshalAs(UnmanagedType.BStr)] string GetName();
        void SetName([MarshalAs(UnmanagedType.BStr)] string name);
        [return:MarshalAs(UnmanagedType.BStr)] string GetDescription();
        void SetDescription([MarshalAs(UnmanagedType.BStr)] string text);
        Guid GetNetworkId();
        int GetDomainType();
        object GetNetworkConnections();
        void GetTimeCreatedAndConnected(out uint a,out uint b,out uint c,out uint d);
        [return:MarshalAs(UnmanagedType.VariantBool)] bool Online();
        [return:MarshalAs(UnmanagedType.VariantBool)] bool Connected();
        int GetConnectivity();
        int GetCategory();
    }
    static Dictionary<Guid,string> TrustedNetworks(){
        var values=new Dictionary<Guid,string>();
        try{
            dynamic manager=Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("DCB00C01-570F-4A9B-8D69-199FDBA5723B")));
            foreach(IConnection connection in manager.GetNetworkConnections()){
                INetwork network=connection.GetNetwork();
                Guid id=connection.GetAdapterId(),profile=network.GetNetworkId();
                if(id!=Guid.Empty&&profile!=Guid.Empty)
                    values[id]=(network.GetCategory()==1?"private.":"manual.")+id.ToString("N")+"."+profile.ToString("N");
            }
        }catch(Exception){ /* Without an identified private network, use manual start only. */ }
        return values;
    }
    public override string ToString(){return Name+"   ·   "+IP;}
    public static bool Private(IPAddress ip){
        byte[] n=ip.GetAddressBytes();
        return n.Length==4&&(n[0]==10||(n[0]==172&&n[1]>=16&&n[1]<32)||(n[0]==192&&n[1]==168));
    }
    public static List<Address> Local(){
        var values=new List<Address>();
        var privateNetworks=TrustedNetworks();
        foreach(var net in NetworkInterface.GetAllNetworkInterfaces().Where(n=>n.OperationalStatus==OperationalStatus.Up && (n.NetworkInterfaceType==NetworkInterfaceType.Wireless80211||n.NetworkInterfaceType==NetworkInterfaceType.Ethernet))){
            foreach(var addr in net.GetIPProperties().UnicastAddresses.Where(a=>Private(a.Address))){
                Guid id;string trusted="";
                if(Guid.TryParse(net.Id,out id))privateNetworks.TryGetValue(id,out trusted);
                var ipv4=net.GetIPProperties().GetIPv4Properties();
                if(ipv4!=null)values.Add(new Address{IP=addr.Address,Name=net.Name,Index=ipv4.Index,Profile=trusted??"",Network=trusted!=null&&trusted.StartsWith("private.")?trusted:""});
            }
        }
        return values.OrderByDescending(a=>a.Network!="").ToList();
    }
}

public sealed class Approval {
    public readonly string Digits,Peer;
    readonly TaskCompletionSource<bool> result=new TaskCompletionSource<bool>();
    public Approval(string digits,string peer){Digits=digits;Peer=peer;}
    public bool Active{get{return !result.Task.IsCompleted;}}
    public void Decide(bool allow){result.TrySetResult(allow);}
    internal bool Wait(TcpClient client){
        var watch=Stopwatch.StartNew();
        try{
            while(!result.Task.Wait(200)){
                if(watch.Elapsed.TotalSeconds>=60 || client.Client.Poll(0,SelectMode.SelectRead))break;
            }
        }finally{Decide(false);}
        return result.Task.Result;
    }
}

public sealed class HomeServer : IDisposable {
    public const int Port=43821;
    readonly Library lib;
    X509Certificate2 certificate;
    volatile TcpListener server;
    readonly HashSet<TcpClient> peers=new HashSet<TcpClient>();
    string token;
    byte[] pin;
    Bonjour beacon;
    Approval pending;
    int checking;
    readonly Stopwatch cooldown=new Stopwatch();
    public Action<Approval> OnRequest;
    public string Profile{get;private set;}
    public string ServiceName{get;private set;}
    public string AddressText{get;private set;}
    public string Status{get{return beacon!=null?beacon.Status:"Автопоиск недоступен. Выберите домашнюю сеть и повторите.";}}
    internal byte[] Pin{get{return (byte[])pin.Clone();}}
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
    public void Start(Address adapter){Start(adapter.IP,adapter.Index);Profile=adapter.Profile;}
    internal void Start(IPAddress ip,int index=0){
        if(!Address.Private(ip)&&!IPAddress.IsLoopback(ip))throw new InvalidOperationException("Выберите домашнюю сеть.");
        Stop();Identity();
        var listener=new TcpListener(ip,Port);
        listener.ExclusiveAddressUse=true;
        listener.Start(8);
        server=listener;
        using(var sha=SHA256.Create())pin=sha.ComputeHash(certificate.RawData);
        ServiceName="InkMind-"+Disk.Sum(pin).Substring(0,6).ToUpperInvariant();
        AddressText=ip.ToString();
        if(!IPAddress.IsLoopback(ip)){
            try{ beacon=new Bonjour(ServiceName,ip,index,pin); }
            catch(Exception){beacon=null;}
        }
        var secret=token;
        var certificatePin=pin;
        Task.Run(()=>Accept(listener,secret,certificatePin));
    }
    async Task Accept(TcpListener active,string secret,byte[] certificatePin){
        while(active==server){
            try{
                var peer=await active.AcceptTcpClientAsync().ConfigureAwait(false);
                var ip=((IPEndPoint)peer.Client.RemoteEndPoint).Address;
                lock(peers){
                    if(active!=server||peers.Count>=6||(!Address.Private(ip)&&!IPAddress.IsLoopback(ip))){peer.Close();continue;}
                    peers.Add(peer);
                }
                ThreadPool.QueueUserWorkItem(delegate{
                    try{Serve(peer,secret,active,certificatePin);}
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
    public class Header {public string proof{get;set;}public string key{get;set;}public string action{get;set;}public Item book{get;set;}}
    static bool Authorized(string key,string actual){
        if(key==null||key.Length!=actual.Length)return false;
        int diff=0;for(int i=0;i<actual.Length;i++)diff|=key[i]^actual[i];return diff==0;
    }
    static byte[] Contribution(string encoded){
        if(encoded==null||encoded.Length!=44)throw new InvalidDataException();
        var decoded=Convert.FromBase64String(encoded);
        if(decoded.Length!=32||Convert.ToBase64String(decoded)!=encoded)throw new InvalidDataException();
        return decoded;
    }
    internal static string Compare(byte[] certificatePin,string expected,byte[] salt,byte[] challenge){
        var seed=Encoding.UTF8.GetBytes("InkMind2").Concat(certificatePin).Concat(salt).ToArray();
        using(var sha=SHA256.Create()){
            if(!Authorized(expected,Convert.ToBase64String(sha.ComputeHash(seed))))return null;
            byte[] hash=sha.ComputeHash(seed.Concat(challenge).ToArray());
            uint value=((uint)hash[0]<<24)|((uint)hash[1]<<16)|((uint)hash[2]<<8)|hash[3];
            return (value%1000000).ToString("D6",CultureInfo.InvariantCulture);
        }
    }
    void Pair(Header hello,TcpClient peer,Stream stream,TcpListener active,string key,byte[] certificatePin){
        Contribution(hello.proof);
        if(Interlocked.CompareExchange(ref checking,1,0)!=0){Reply(stream,new {ok=false,reason="busy"});return;}
        try{
            if(OnRequest==null||active!=server){Reply(stream,new {ok=false});return;}
            if(cooldown.IsRunning && cooldown.ElapsedMilliseconds<4000){Reply(stream,new {ok=false,reason="busy"});return;}
            byte[] challenge=RandomKey();
            Reply(stream,new {ok=true,challenge=Convert.ToBase64String(challenge)});
            peer.ReceiveTimeout=8000;
            var confirm=Disk.Json().Deserialize<Header>(Encoding.UTF8.GetString(Read(stream,1024)));
            if(confirm==null||confirm.action!="confirm"){Reply(stream,new {ok=false});return;}
            string number=Compare(certificatePin,hello.proof,Contribution(confirm.proof),challenge);
            if(number==null){Reply(stream,new {ok=false});return;}
            var approval=new Approval(number,((IPEndPoint)peer.Client.RemoteEndPoint).Address.ToString());
            lock(peers){
                if(active!=server)return;
                pending=approval;
            }
            cooldown.Restart();
            OnRequest(approval);
            if(approval.Wait(peer) && active==server){
                cooldown.Reset();
                Reply(stream,new{ok=true,access=key});
            }else Reply(stream,new {ok=false});
        }finally{
            lock(peers){if(pending!=null)pending.Decide(false);pending=null;}
            Interlocked.Exchange(ref checking,0);
        }
    }
    void Serve(TcpClient peer,string key,TcpListener active,byte[] certificatePin){
        peer.NoDelay=true;
        peer.ReceiveTimeout=30000;peer.SendTimeout=30000;
        using(var stream=new SslStream(peer.GetStream(),false)){
            stream.AuthenticateAsServer(certificate,false,SslProtocols.Tls12,false);
            var header=Disk.Json().Deserialize<Header>(Encoding.UTF8.GetString(Read(stream,4096)));
            if(header!=null&&header.action=="pair"){Pair(header,peer,stream,active,key,certificatePin);return;}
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
            var active=server;server=null;Profile="";AddressText="";ServiceName="";
            if(pending!=null)pending.Decide(false);
            if(beacon!=null){beacon.Dispose();beacon=null;}
            if(active!=null)active.Stop();
            foreach(var client in peers)client.Close();
        }
    }
    public void Dispose(){Stop();if(certificate!=null)certificate.Dispose();}
}
}
