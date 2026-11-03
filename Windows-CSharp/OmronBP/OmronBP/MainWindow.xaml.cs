// ทดสอบผ่าน virtual Bluetooth ด้วย emulator HEM7600T ("emulator HEM7600T/omron_emulator.py":
// โหมด BLE จริงผ่าน bless และโหมด --dump สำหรับ unit test โดยไม่ใช้ Bluetooth)
// MainWindow: ปุ่มสแกน, ค่าล่าสุด, ประวัติจัดกลุ่มตามวัน (dd/MM/yyyy HH:mm) พร้อมสีตามระดับความดัน
using System.Windows;
using System.Windows.Data;
using System.Windows.Media;

namespace OmronBP;

/// <summary>แถวแสดงผลในรายการประวัติ</summary>
public sealed record HistoryRow(string Group, string Time, string Sys, string Dia, string Hr, string Level, Brush Color, string Warn);

public partial class MainWindow : Window
{
    private readonly ReadingStore _store = new(ReadingStore.DefaultPath);
    private readonly BleReader _ble = new();
    private bool _scanning;

    /// <summary>สร้างหน้าต่าง ผูก event BLE และโหลดประวัติ</summary>
    public MainWindow()
    {
        InitializeComponent();
        _ble.Status += m => Dispatcher.Invoke(() => StatusText.Text = m);
        _ble.Reading += (r, model) => Dispatcher.Invoke(() => OnReading(r, model));
        Closed += (_, _) => _ble.Dispose();
        Refresh();
    }

    /// <summary>สลับเริ่ม/หยุดสแกน</summary>
    private void OnScanClick(object sender, RoutedEventArgs e)
    {
        _scanning = !_scanning;
        if (_scanning) _ble.Start(); else _ble.Stop();
        ScanButton.Content = _scanning ? "หยุดสแกน" : "เริ่มสแกน";
    }

    /// <summary>ได้ค่าใหม่: บันทึก แสดงค่าล่าสุดด้วยสีระดับ แล้วรีเฟรชประวัติ</summary>
    private void OnReading(BpReading r, string model)
    {
        bool saved = _store.Save(r, model);
        int lv = BpLevels.Level(r.Systolic, r.Diastolic);
        LatestText.Text = $"{F(r.Systolic)}/{F(r.Diastolic)} mmHg  HR {F(r.Pulse)}  ({BpLevels.Levels[lv].Name})" + (saved ? "" : " [ซ้ำ]");
        LatestText.Foreground = Brush(BpLevels.Levels[lv].Color);
        Refresh();
    }

    /// <summary>โหลดข้อมูลจาก SQLite แล้วจัดกลุ่มตามวันด้วย CollectionView</summary>
    private void Refresh()
    {
        var rows = new List<HistoryRow>();
        foreach (var g in ReadingStore.GroupByDay(_store.All()))
            foreach (var r in g.Items)
            {
                int lv = BpLevels.Level(r.Systolic, r.Diastolic);
                rows.Add(new HistoryRow(g.Header, r.MeasuredAt.ToString("dd/MM/yyyy HH:mm"), F(r.Systolic), F(r.Diastolic), F(r.Pulse),
                    BpLevels.Levels[lv].Name, Brush(BpLevels.Levels[lv].Color), string.Join(", ", BpParser.WarningsFor(r.Status))));
            }
        var view = new ListCollectionView(rows);
        view.GroupDescriptions.Add(new PropertyGroupDescription(nameof(HistoryRow.Group)));
        HistoryList.ItemsSource = view;
    }

    /// <summary>จัดรูปแบบตัวเลข (ไม่มีค่า = "-")</summary>
    private static string F(double? v) => v is null ? "-" : Math.Round(v.Value).ToString();

    /// <summary>สร้าง Brush จากรหัสสี hex</summary>
    private static Brush Brush(string hex) => new SolidColorBrush((Color)ColorConverter.ConvertFromString(hex));
}
