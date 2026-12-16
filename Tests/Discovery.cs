using System;
using System.Linq;
using System.Threading;
using System.Runtime.InteropServices;
using System.Collections.Generic;
using InkMind;

// Opt-in Windows DNS-SD round trip. Does not create a library or open a TCP port.
class DiscoveryTest {
    [StructLayout(LayoutKind.Sequential)]
    struct Request {public int version,index; public IntPtr query,callback,context;}
    [StructLayout(LayoutKind.Sequential)]
    struct Instance {
        public IntPtr service,host,ip,ipv6;
        public ushort port,priority,weight;
        public int count;
        public IntPtr keys,values;
        public uint index;
    }
    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    delegate void Completion(uint error, IntPtr context,IntPtr instance);
    [DllImport("dnsapi.dll",ExactSpelling=true)]
    static extern uint DnsServiceResolve(IntPtr req,IntPtr cancel);
    [DllImport("dnsapi.dll",ExactSpelling=true)]
    static extern uint DnsServiceResolveCancel(IntPtr cancel);
    [DllImport("dnsapi.dll",ExactSpelling=true)]
    static extern void DnsServiceFreeInstance(IntPtr instance);
    static readonly Completion Completed=OnResult;
    static readonly ManualResetEvent signal=new ManualResetEvent(false);
    static string ip;
    static bool verified;
    static void OnResult(uint code,IntPtr context,IntPtr instance){
        try{
            if(code!=0||instance==IntPtr.Zero)return;
            var i=(Instance)Marshal.PtrToStructure(instance,typeof(Instance));
            if(i.count!=3||i.port!=43821)return;
            var map=new Dictionary<string,string>();
            for(int j=0;j<i.count;j++){
                string key=Marshal.PtrToStringUni(Marshal.ReadIntPtr(i.keys,j*IntPtr.Size));
                map[key]=Marshal.PtrToStringUni(Marshal.ReadIntPtr(i.values,j*IntPtr.Size));
            }
            // Same synthetic fingerprint as the iPad parser test.
            verified=map.ContainsKey("v")&&map["v"]=="2"&&map.ContainsKey("ip")&&map["ip"]==ip
                &&map.ContainsKey("pin")&&map["pin"]=="//79/Pv6+fj39vX08/Lx8O/u7ezr6uno5+bl5OPi4eA";
        }finally{
            if(instance!=IntPtr.Zero)DnsServiceFreeInstance(instance);
            signal.Set();
        }
    }
    static bool Resolve(string name,int index){
        var req=new Request{version=1,index=index,query=Marshal.StringToHGlobalUni(name+"._inkmind._tcp.local"),
            callback=Marshal.GetFunctionPointerForDelegate(Completed)};
        var p=Marshal.AllocHGlobal(Marshal.SizeOf(req));Marshal.StructureToPtr(req,p,false);
        var cancel=Marshal.AllocHGlobal(IntPtr.Size);Marshal.WriteIntPtr(cancel,IntPtr.Zero);
        uint code=DnsServiceResolve(p,cancel);
        if(code==9506 && !signal.WaitOne(9000)){
            DnsServiceResolveCancel(cancel);
            // If Windows still owns the request, let test process exit reclaim it.
            if(!signal.WaitOne(2000))return false;
        }
        Marshal.FreeHGlobal(req.query);Marshal.FreeHGlobal(p);Marshal.FreeHGlobal(cancel);
        return verified;
    }
    static int Main(){
        var adapter=Address.Local().FirstOrDefault();
        if(adapter==null){Console.WriteLine("No eligible network adapter.");return 2;}
        var name="InkMind-test-"+Guid.NewGuid().ToString("N").Substring(0,6);
        ip=adapter.IP.ToString();
        var pin=Enumerable.Range(0,32).Select(n=>(byte)(255-n)).ToArray();
        using(var pub=new Bonjour(name,adapter.IP,adapter.Index,pin)){
            for(int i=0;i<60&&!pub.Published;i++)Thread.Sleep(100);
            if(!pub.Published||!Resolve(name,adapter.Index)){Console.WriteLine("Failed: "+pub.Status);return 1;}
        }
        Console.WriteLine("OK Windows DNS-SD register + resolve, port, TXT version, IPv4, SHA-256.");
        return 0;
    }
}
