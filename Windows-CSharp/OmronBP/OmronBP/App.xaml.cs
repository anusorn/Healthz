// ทดสอบผ่าน virtual Bluetooth ด้วย emulator HEM7600T ("emulator HEM7600T/omron_emulator.py":
// โหมด BLE จริงผ่าน bless และโหมด --dump สำหรับ unit test โดยไม่ใช้ Bluetooth)
// App: เปิดหน้าต่างหลัก หรือโหมด CLI "--scan <วินาที>" สำหรับทดสอบ BLE จริงกับ emulator (log ลง scan_log.txt)
using System.Runtime.InteropServices;
using System.Windows;

namespace OmronBP;

public partial class App : Application
{
    [DllImport("kernel32.dll")] private static extern bool AttachConsole(int pid);

    /// <summary>เลือกโหมด: --scan N = สแกน/เชื่อมต่อ/รับค่าแบบไม่มีหน้าต่าง แล้วออก; ปกติ = เปิด MainWindow</summary>
    private async void OnStartup(object sender, StartupEventArgs e)
    {
        if (e.Args.Length > 0 && e.Args[0] == "--scan")
        {
            ShutdownMode = ShutdownMode.OnExplicitShutdown;
            AttachConsole(-1);
            int secs = e.Args.Length > 1 && int.TryParse(e.Args[1], out var s) ? s : 30;
            var log = Path.Combine(AppContext.BaseDirectory, "scan_log.txt");
            File.WriteAllText(log, "");
            void W(string m) { var line = DateTime.Now.ToString("HH:mm:ss ") + m; Console.WriteLine(line); File.AppendAllText(log, line + Environment.NewLine); }
            var store = new ReadingStore(ReadingStore.DefaultPath);
            int got = 0;
            using var ble = new BleReader();
            ble.Status += W;
            ble.Reading += (r, model) => { got++; W($"READING {r.Systolic}/{r.Diastolic} HR {r.Pulse} ts {r.Timestamp:dd/MM/yyyy HH:mm} saved={store.Save(r, model)}"); };
            ble.Start();
            await Task.Delay(TimeSpan.FromSeconds(secs));
            W($"END readings={got}");
            Shutdown(got > 0 ? 0 : 2);
            return;
        }
        new MainWindow().Show();
    }
}
