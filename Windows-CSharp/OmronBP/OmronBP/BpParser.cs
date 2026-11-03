// ทดสอบผ่าน virtual Bluetooth ด้วย emulator HEM7600T ("emulator HEM7600T/omron_emulator.py":
// โหมด BLE จริงผ่าน bless และโหมด --dump สำหรับ unit test โดยไม่ใช้ Bluetooth)
// BpParser: ถอดรหัส Blood Pressure Measurement (0x2A35) ตรรกะเดียวกับ Windows/omron_bp_windows.py
using System.Buffers.Binary;

namespace OmronBP;

/// <summary>ค่าที่วัดได้หนึ่งครั้ง (หน่วย mmHg เสมอ)</summary>
public sealed record BpReading(double? Systolic, double? Diastolic, double? Map, DateTime? Timestamp,
                               double? Pulse, int? UserId, int? Status);

public static class BpParser
{
    /// <summary>UUID ของ Blood Pressure Service (0x1810)</summary>
    public static readonly Guid ServiceUuid = Guid.Parse("00001810-0000-1000-8000-00805f9b34fb");
    /// <summary>UUID ของ Blood Pressure Measurement (0x2A35, indicate)</summary>
    public static readonly Guid MeasurementUuid = Guid.Parse("00002a35-0000-1000-8000-00805f9b34fb");

    /// <summary>บิตสถานะที่ใช้เตือนผู้ใช้ (เหมือน WARN ใน Python)</summary>
    public static readonly (int Bit, string Text)[] Warnings =
    {
        (0x01, "ขยับตัวขณะวัด"), (0x02, "ผ้าพันแขนหลวม"), (0x04, "ชีพจรไม่สม่ำเสมอ"), (0x20, "ตำแหน่งวัดไม่ถูกต้อง"),
    };

    /// <summary>แปลง IEEE-11073 SFLOAT 16 บิต (mantissa 12 บิต, exponent 4 บิต) เป็น double; ค่าพิเศษ NaN/NRes/INF คืน null</summary>
    public static double? SFloat(ushort raw)
    {
        int m = raw & 0x0FFF, e = raw >> 12;
        if (m is 0x07FF or 0x0800 or 0x07FE or 0x0802 or 0x0801) return null;   // ค่าสงวน
        if (m >= 0x0800) m -= 0x1000;                                            // mantissa มีเครื่องหมาย
        if (e >= 0x8) e -= 0x10;                                                 // exponent มีเครื่องหมาย
        return m * Math.Pow(10, e);
    }

    /// <summary>แปลง kPa เป็น mmHg เมื่อ flag หน่วยเป็น kPa</summary>
    private static double? ToMmHg(double? v, bool kpa) => v is null ? null : (kpa ? v * 7.50062 : v);

    /// <summary>ถอดรหัส payload 0x2A35 ทั้งก้อนตาม flags (หน่วย, timestamp, pulse, user id, status)</summary>
    public static BpReading Parse(ReadOnlySpan<byte> data)
    {
        if (data.Length < 7) throw new ArgumentException("payload สั้นเกินไป", nameof(data));
        byte f = data[0]; int i = 1;
        bool kpa = (f & 0x01) != 0;
        // ค่า systolic / diastolic / MAP เรียงกันเป็น SFLOAT little-endian
        double? s = ToMmHg(SFloat(U16(data, i)), kpa), d = ToMmHg(SFloat(U16(data, i + 2)), kpa),
                mp = ToMmHg(SFloat(U16(data, i + 4)), kpa);
        i += 6;
        DateTime? ts = null; double? pulse = null; int? uid = null, status = null;
        if ((f & 0x02) != 0)   // มี timestamp: ปี(2) เดือน วัน ชม. นาที วินาที
        {
            try { ts = new DateTime(U16(data, i), data[i + 2], data[i + 3], data[i + 4], data[i + 5], data[i + 6]); }
            catch (ArgumentOutOfRangeException) { }   // วันที่ไม่ถูกต้อง -> ไม่ใส่ timestamp เหมือน Python
            i += 7;
        }
        if ((f & 0x04) != 0) { pulse = SFloat(U16(data, i)); i += 2; }   // ชีพจร
        if ((f & 0x08) != 0) { uid = data[i]; i += 1; }                   // user id
        if ((f & 0x10) != 0) { status = U16(data, i); i += 2; }           // measurement status
        return new BpReading(s, d, mp, ts, pulse, uid, status);
    }

    /// <summary>คืนข้อความเตือนจากบิต status</summary>
    public static IReadOnlyList<string> WarningsFor(int? status) =>
        status is int st ? Warnings.Where(w => (st & w.Bit) != 0).Select(w => w.Text).ToList() : new List<string>();

    /// <summary>อ่าน uint16 little-endian จากตำแหน่ง i</summary>
    private static ushort U16(ReadOnlySpan<byte> d, int i) => BinaryPrimitives.ReadUInt16LittleEndian(d.Slice(i, 2));

    /// <summary>แปลงสตริง hex (เช่นจาก emulator --dump) เป็น byte[]</summary>
    public static byte[] FromHex(string hex) => Convert.FromHexString(hex.Trim());
}
