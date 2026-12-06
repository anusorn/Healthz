// ทดสอบผ่าน virtual Bluetooth ด้วย emulator HEM7600T ("emulator HEM7600T/omron_emulator.py":
// โหมด BLE จริงผ่าน bless และโหมด --dump สำหรับ unit test โดยไม่ใช้ Bluetooth)
// BleReader: สแกน HEM-7600T ด้วย Windows.Devices.Bluetooth, เชื่อมต่อ, subscribe 0x2A35 แบบ indicate
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.Advertisement;
using Windows.Devices.Bluetooth.GenericAttributeProfile;
using Windows.Storage.Streams;

namespace OmronBP;

public sealed class BleReader : IDisposable
{
    private static readonly string[] NameKeys = { "7600", "EVOLV", "BLESMART", "OMRON", "BP7000" };
    private readonly BluetoothLEAdvertisementWatcher _watcher = new() { ScanningMode = BluetoothLEScanningMode.Active };
    private BluetoothLEDevice? _device;
    private GattCharacteristic? _bpm;
    private int _connecting;

    /// <summary>แจ้งข้อความสถานะ (ภาษาไทย)</summary>
    public event Action<string>? Status;
    /// <summary>แจ้งเมื่อได้ค่าความดันใหม่ พร้อมชื่อรุ่นจากชื่อที่โฆษณา</summary>
    public event Action<BpReading, string>? Reading;

    /// <summary>ตั้งค่า watcher</summary>
    public BleReader() => _watcher.Received += OnAdvertisement;

    /// <summary>ตรวจว่าโฆษณาเป็นเครื่อง Omron (ชื่อหรือ service 0x1810)</summary>
    public static bool IsOmron(string? name, IEnumerable<Guid> services) =>
        NameKeys.Any(k => (name ?? "").ToUpperInvariant().Contains(k)) || services.Contains(BpParser.ServiceUuid);

    /// <summary>เริ่มสแกน</summary>
    public void Start() { _watcher.Start(); Status?.Invoke("กำลังสแกนหา HEM-7600T..."); }

    /// <summary>หยุดสแกนและตัดการเชื่อมต่อ</summary>
    public void Stop() { _watcher.Stop(); Disconnect(); Status?.Invoke("หยุดสแกนแล้ว"); }

    /// <summary>เมื่อเจอโฆษณา: ถ้าเป็น Omron ให้หยุดสแกนแล้วเชื่อมต่อ</summary>
    private async void OnAdvertisement(BluetoothLEAdvertisementWatcher w, BluetoothLEAdvertisementReceivedEventArgs e)
    {
        string name = e.Advertisement.LocalName;
        if (!IsOmron(name, e.Advertisement.ServiceUuids)) return;
        if (Interlocked.Exchange(ref _connecting, 1) == 1) return;   // กันเชื่อมต่อซ้อน
        _watcher.Stop();
        Status?.Invoke($"พบ {name} ({e.BluetoothAddress:X12}) RSSI {e.RawSignalStrengthInDBm} กำลังเชื่อมต่อ...");
        try { await ConnectAsync(e.BluetoothAddress, name); }
        catch (Exception ex) { Status?.Invoke("เชื่อมต่อไม่สำเร็จ: " + ex.Message); Restart(); }
    }

    /// <summary>เชื่อมต่อ หา service 0x1810 / char 0x2A35 และเปิด indicate</summary>
    private async Task ConnectAsync(ulong address, string name)
    {
        _device = await BluetoothLEDevice.FromBluetoothAddressAsync(address) ?? throw new Exception("เปิดอุปกรณ์ไม่ได้");
        _device.ConnectionStatusChanged += (d, _) =>
        {
            if (d.ConnectionStatus == BluetoothConnectionStatus.Disconnected) { Status?.Invoke("ตัดการเชื่อมต่อ สแกนใหม่"); Restart(); }
        };
        var svc = await _device.GetGattServicesForUuidAsync(BpParser.ServiceUuid, BluetoothCacheMode.Uncached);
        if (svc.Status != GattCommunicationStatus.Success || svc.Services.Count == 0) throw new Exception("ไม่พบ service 0x1810: " + svc.Status);
        var ch = await svc.Services[0].GetCharacteristicsForUuidAsync(BpParser.MeasurementUuid, BluetoothCacheMode.Uncached);
        if (ch.Status != GattCommunicationStatus.Success || ch.Characteristics.Count == 0) throw new Exception("ไม่พบ 0x2A35: " + ch.Status);
        _bpm = ch.Characteristics[0];
        _bpm.ValueChanged += (c, a) => Reading?.Invoke(BpParser.Parse(ToBytes(a.CharacteristicValue)), ModelFrom(name));
        var st = await _bpm.WriteClientCharacteristicConfigurationDescriptorAsync(GattClientCharacteristicConfigurationDescriptorValue.Indicate);
        if (st != GattCommunicationStatus.Success) throw new Exception("เปิด indicate ไม่ได้: " + st);
        Status?.Invoke("เชื่อมต่อแล้ว รอค่าจากเครื่อง (indicate)");
    }

    /// <summary>ดึงชื่อรุ่นจากชื่อโฆษณาด้วย regex HEM[-_]?\d{4}[A-Z]{0,2}</summary>
    public static string ModelFrom(string? name)
    {
        var m = System.Text.RegularExpressions.Regex.Match(name ?? "", @"HEM[-_]?(\d{4}[A-Z]{0,2})", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
        return m.Success ? "HEM-" + m.Groups[1].Value.ToUpperInvariant() : "HEM-7600T";
    }

    /// <summary>แปลง IBuffer เป็น byte[]</summary>
    private static byte[] ToBytes(IBuffer buf) { var b = new byte[buf.Length]; DataReader.FromBuffer(buf).ReadBytes(b); return b; }

    /// <summary>ตัดการเชื่อมต่อแล้วเริ่มสแกนใหม่</summary>
    private void Restart() { Disconnect(); try { _watcher.Start(); } catch { } }

    /// <summary>ปล่อยอุปกรณ์ที่เชื่อมต่ออยู่</summary>
    private void Disconnect() { _bpm = null; _device?.Dispose(); _device = null; Interlocked.Exchange(ref _connecting, 0); }

    /// <summary>คืนทรัพยากร</summary>
    public void Dispose() { _watcher.Stop(); Disconnect(); }
}
