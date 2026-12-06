// ทดสอบผ่าน virtual Bluetooth ด้วย emulator HEM7600T ("emulator HEM7600T/omron_emulator.py":
// โหมด BLE จริงผ่าน bless และโหมด --dump สำหรับ unit test โดยไม่ใช้ Bluetooth)
// ParserTests: ทดสอบ SFLOAT, flags, timestamp, pulse, status, kPa และระดับความดัน
using OmronBP;
using Xunit;

public class ParserTests
{
    /// <summary>SFLOAT exponent 0, ลบ, exponent ลบ และค่าสงวน</summary>
    [Theory]
    [InlineData((ushort)0x0078, 120.0)]
    [InlineData((ushort)0x0FFF, -1.0)]
    [InlineData((ushort)0xF4D2, 123.4)]
    public void SFloat_Values(ushort raw, double expected) => Assert.Equal(expected, BpParser.SFloat(raw)!.Value, 6);

    /// <summary>ค่าสงวน NaN/NRes/±INF คืน null</summary>
    [Theory]
    [InlineData((ushort)0x07FF)] [InlineData((ushort)0x0800)] [InlineData((ushort)0x07FE)]
    [InlineData((ushort)0x0802)] [InlineData((ushort)0x0801)]
    public void SFloat_Reserved(ushort raw) => Assert.Null(BpParser.SFloat(raw));

    /// <summary>payload ขั้นต่ำ flags 0x00: มีแค่ SYS/DIA/MAP</summary>
    [Fact]
    public void Parse_MinimalFlags()
    {
        var r = BpParser.Parse(new byte[] { 0x00, 0x78, 0, 0x50, 0, 0x5D, 0 });
        Assert.Equal(120, r.Systolic); Assert.Equal(80, r.Diastolic); Assert.Equal(93, r.Map);
        Assert.Null(r.Timestamp); Assert.Null(r.Pulse); Assert.Null(r.UserId); Assert.Null(r.Status);
    }

    /// <summary>flags 0x1E ครบทุกฟิลด์ และบิต status → คำเตือน</summary>
    [Fact]
    public void Parse_FullFlags_WithStatus()
    {
        var r = BpParser.Parse(BpParser.FromHex("1e8c005a006c00ea070b030e2d0f4800020500"));
        Assert.Equal(140, r.Systolic); Assert.Equal(90, r.Diastolic);
        Assert.Equal(new DateTime(2026, 11, 3, 14, 45, 15), r.Timestamp);
        Assert.Equal(72, r.Pulse); Assert.Equal(2, r.UserId); Assert.Equal(5, r.Status);
        Assert.Equal(new[] { "ขยับตัวขณะวัด", "ชีพจรไม่สม่ำเสมอ" }, BpParser.WarningsFor(r.Status));
    }

    /// <summary>หน่วย kPa ถูกแปลงเป็น mmHg</summary>
    [Fact]
    public void Parse_Kpa_ConvertsToMmHg()
    {
        var r = BpParser.Parse(new byte[] { 0x01, 0x10, 0, 0x0B, 0, 0x0D, 0 });   // 16 / 11 / 13 kPa
        Assert.Equal(16 * 7.50062, r.Systolic!.Value, 4);
    }

    /// <summary>วันที่ผิด (เดือน 13) → timestamp เป็น null แต่ฟิลด์ถัดไปยังถูก</summary>
    [Fact]
    public void Parse_InvalidDate_IsNull()
    {
        var r = BpParser.Parse(BpParser.FromHex("066e0046005200ea070d010700004800"));
        Assert.Null(r.Timestamp); Assert.Equal(72, r.Pulse);
    }

    /// <summary>payload สั้นเกินไปโยน exception</summary>
    [Fact]
    public void Parse_TooShort_Throws() => Assert.Throws<ArgumentException>(() => BpParser.Parse(new byte[] { 0x1E, 1 }));

    /// <summary>ขอบเขตระดับ: ต่ำ/ปกติ/ค่อนข้างสูง/สูง</summary>
    [Theory]
    [InlineData(85.0, 70.0, 0)] [InlineData(110.0, 55.0, 0)] [InlineData(115.0, 75.0, 1)] [InlineData(120.0, 70.0, 2)]
    [InlineData(118.0, 80.0, 2)] [InlineData(140.0, 70.0, 3)] [InlineData(130.0, 90.0, 3)] [InlineData(null, null, 1)]
    public void Levels(double? s, double? d, int expected) => Assert.Equal(expected, BpLevels.Level(s, d));

    /// <summary>ชื่อรุ่นจากชื่อโฆษณา</summary>
    [Theory]
    [InlineData("BLESmart_HEM7600T-EMU", "HEM-7600T")] [InlineData("HEM-7156T", "HEM-7156T")] [InlineData("Unknown", "HEM-7600T")]
    public void ModelFromName(string name, string model) => Assert.Equal(model, BleReader.ModelFrom(name));

    /// <summary>ตรวจจับเครื่อง Omron จากชื่อหรือ service</summary>
    [Fact]
    public void IsOmron_ByNameOrService()
    {
        Assert.True(BleReader.IsOmron("BLESmart_HEM7600T-EMU", Array.Empty<Guid>()));
        Assert.True(BleReader.IsOmron(null, new[] { BpParser.ServiceUuid }));
        Assert.False(BleReader.IsOmron("Mouse", Array.Empty<Guid>()));
    }
}
