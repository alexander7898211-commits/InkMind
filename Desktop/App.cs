using System;
using System.IO;
using System.Threading;
using System.Windows.Forms;

[assembly: System.Reflection.AssemblyTitle("InkMind")]
[assembly: System.Reflection.AssemblyProduct("InkMind")]
[assembly: System.Reflection.AssemblyDescription("Семейная библиотека")]
[assembly: System.Reflection.AssemblyVersion("0.5.1.0")]
namespace InkMind {
static class App {
    [STAThread] static void Main(){
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.ThreadException+=(s,e)=>MessageBox.Show(e.Exception.GetBaseException().Message,"InkMind");
        bool first;
        using(var mutex=new Mutex(true,@"Local\InkMind.Family.Desktop.1",out first)){
            if(!first){MessageBox.Show("InkMind уже запущен. Откройте его на панели задач.","InkMind");return;}
            try{
                var root=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"InkMind","Family");
                Application.Run(new Shelf(new Library(root)));
            }catch(Exception e){MessageBox.Show(e.GetBaseException().Message,"InkMind");}
        }
    }
}
}
