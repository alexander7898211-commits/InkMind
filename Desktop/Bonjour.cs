using System;
using System.Net;
using System.Runtime.InteropServices;
using System.Threading;

namespace InkMind {
// DNS-SD registration on the selected interface only. Windows owns the
// multicast socket. No file names, reader names or access token in TXT.
internal sealed class Bonjour : IDisposable {
    const uint Pending=9506;
    [StructLayout(LayoutKind.Sequential)]
    struct Request {
        public uint version,index;
        public IntPtr instance,callback,context,credentials;
        public int unicast;
    }
    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    delegate void Completion(uint error,IntPtr context,IntPtr instance);
    static readonly Completion Completed=OnResult;

    [DllImport("dnsapi.dll",ExactSpelling=true,CharSet=CharSet.Unicode)]
    static extern IntPtr DnsServiceConstructInstance(string service,string host,ref uint ipv4,IntPtr ipv6,
        ushort port,ushort priority,ushort weight,uint count,
        [MarshalAs(UnmanagedType.LPArray,ArraySubType=UnmanagedType.LPWStr)]string[] keys,
        [MarshalAs(UnmanagedType.LPArray,ArraySubType=UnmanagedType.LPWStr)]string[] values);
    [DllImport("dnsapi.dll",ExactSpelling=true)]
    static extern uint DnsServiceRegister(IntPtr request,IntPtr cancel);
    [DllImport("dnsapi.dll",ExactSpelling=true)]
    static extern uint DnsServiceDeRegister(IntPtr request,IntPtr cancel);
    [DllImport("dnsapi.dll",ExactSpelling=true)]
    static extern void DnsServiceFreeInstance(IntPtr instance);

    readonly object gate=new object();
    IntPtr storage,original,registered;
    GCHandle handle;
    Request request;
    bool stopped,removing;
    volatile string status="Объявляю полку в сети…";
    public string Status{get{return status;}}
    public bool Published {get{lock(gate){return !stopped && registered!=IntPtr.Zero;}}}

    internal static string[] Metadata(IPAddress ip,byte[] pin){
        // Some DNS-SD resolvers discard trailing "=" in TXT values.
        return new[]{"2",ip.ToString(),Convert.ToBase64String(pin).TrimEnd('=')};
    }
    internal Bonjour(string name,IPAddress ip,int index,byte[] pin) {
        if(index<=0||!Address.Private(ip))throw new ArgumentException("Нет выбранного интерфейса.");
        uint bytes=BitConverter.ToUInt32(ip.GetAddressBytes(),0);
        lock(gate){
            try{
                original=DnsServiceConstructInstance(name+"._inkmind._tcp.local",Dns.GetHostName()+".local",ref bytes,IntPtr.Zero,
                    HomeServer.Port,0,0,3,new[]{"v","ip","pin"},Metadata(ip,pin));
                if(original==IntPtr.Zero)throw new InvalidOperationException("Windows не создала службу поиска.");
                handle=GCHandle.Alloc(this);
                request=new Request {version=1,index=(uint)index,instance=original,
                    callback=Marshal.GetFunctionPointerForDelegate(Completed),context=GCHandle.ToIntPtr(handle)};
                storage=Marshal.AllocHGlobal(Marshal.SizeOf(typeof(Request)));
                Marshal.StructureToPtr(request,storage,false);
                var result=DnsServiceRegister(storage,IntPtr.Zero);
                if(result!=Pending && result!=0)Fail(result);
            }catch{Release();throw;}
        }
    }
    static void OnResult(uint code,IntPtr context,IntPtr instance){
        var owner=(Bonjour)GCHandle.FromIntPtr(context).Target;
        lock(owner.gate) {
            if(owner.removing||code!=0||instance==IntPtr.Zero) {
                if(instance!=IntPtr.Zero && instance!=owner.registered && instance!=owner.original)DnsServiceFreeInstance(instance);
                if(owner.removing)owner.Release();else owner.Fail(code);
                return;
            }
            owner.registered=instance;
            owner.status="Полка видна в домашней сети";
            if(owner.stopped)owner.Withdraw();
        }
    }
    void Fail(uint code){
        status="Автопоиск недоступен. Ошибка Windows "+code+". Перезапустите обмен.";
        Release();
    }
    void Withdraw(){
        removing=true;
        request.instance=registered;
        Marshal.StructureToPtr(request,storage,false);
        uint code=DnsServiceDeRegister(storage,IntPtr.Zero);
        if(code!=Pending && code!=0)Release();
    }
    void Release(){
        if(registered!=IntPtr.Zero && registered!=original)DnsServiceFreeInstance(registered);
        if(original!=IntPtr.Zero)DnsServiceFreeInstance(original);
        if(storage!=IntPtr.Zero)Marshal.FreeHGlobal(storage);
        if(handle.IsAllocated)handle.Free();
        registered=original=storage=IntPtr.Zero;
        Monitor.PulseAll(gate);
    }
    public void Dispose(){
        lock(gate){
            if(stopped)return;
            stopped=true;
            if(registered!=IntPtr.Zero)Withdraw();
            // The final DNS callback can arrive on a Windows worker during CLR
            // shutdown. Release the lock while it finishes deregistration.
            // If DNS is stalled, the GCHandle keeps native storage alive.
            if(storage!=IntPtr.Zero)Monitor.Wait(gate,2500);
        }
    }
}
}
