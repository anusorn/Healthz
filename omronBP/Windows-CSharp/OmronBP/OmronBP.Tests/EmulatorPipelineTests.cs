// ทดสอบผ่าน virtual Bluetooth ด้วย emulator HEM7600T ("emulator HEM7600T/omron_emulator.py":
// โหมด BLE จริงผ่าน bless และโหมด --dump สำหรับ unit test โดยไม่ใช้ Bluetooth)
// EmulatorPipelineTests: ป้อน indication payload ที่ emulator สร้าง (8 ค่า flags 0x1E) ผ่าน parser → SQLite → จัดกลุ่มตามวัน
// แหล่ง payload: รัน "omron_emulator.py --dump 8" (seed 7600, เวลาแน่นอน) ถ้ามี Python;
// ถ้าไม่มี ใช้สำเนาด้านล่างที่คัดลอกจากผลลัพธ์ของคำสั่งเดียวกัน (ทดสอบแล้วว่าตรงกันเมื่อ Python พร้อม)
using System.Diagnostics;
using OmronBP;
using Xunit;

public class EmulatorPipelineTests
{
    /// <summary>สำเนาผลลัพธ์ "py omron_emulator.py --dump 8" (seed 7600) สำหรับเครื่องที่ไม่มี Python</summary>
    public static readonly string[] Fallback =
    {
        "1e6c0047005300ea070b01071e004700010000", "1e6c004d005700ea070b010d1e003f00010000",
        "1e70004d005900ea070b01131e003e00010000", "1e710045005400ea070b02071e004300010000",
        "1e6c004b005600ea070b020d1e004600010000", "1e70004c005800ea070b02131e004a00010000",
        "1e700046005400ea070b03071e004b00010000", "1e730049005700ea070b030d1e003f00010000",
    };

    /// <summary>หา omron_emulator.py โดยไล่ขึ้นจากโฟลเดอร์ทดสอบไปยัง root ของ repo</summary>
    private static string? EmulatorPath()
    {
        for (var d = new DirectoryInfo(AppContext.BaseDirectory); d != null; d = d.Parent)
        {
            var p = Path.Combine(d.FullName, "emulator HEM7600T", "omron_emulator.py");
            if (File.Exists(p)) return p;
        }
        return null;
    }

    /// <summary>รัน emulator โหมด --dump แล้วคืน payload hex; คืน null ถ้ารันไม่ได้</summary>
    public static string[]? FromEmulator()
    {
        var path = EmulatorPath();
        if (path == null) return null;
        foreach (var exe in new[] { "py", "python" })
        {
            try
            {
                var psi = new ProcessStartInfo(exe) { RedirectStandardOutput = true, UseShellExecute = false, CreateNoWindow = true };
                if (exe == "py") psi.ArgumentList.Add("-3");
                psi.ArgumentList.Add(path); psi.ArgumentList.Add("--dump"); psi.ArgumentList.Add("8");
                using var p = Process.Start(psi)!;
                var lines = p.StandardOutput.ReadToEnd().Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
                p.WaitForExit(15000);
                if (p.ExitCode == 0 && lines.Length == 8) return lines;
            }
            catch (System.ComponentModel.Win32Exception) { }   // ไม่มี python ตัวนี้
        }
        return null;
    }

    /// <summary>payload ที่ใช้ทดสอบ: จาก emulator ถ้าได้ ไม่งั้นใช้สำเนา</summary>
    private static string[] Payloads => FromEmulator() ?? Fallback;

    /// <summary>ถ้ารัน emulator ได้ ผลต้องตรงกับสำเนาทุกไบต์ (กันสำเนาล้าสมัย)</summary>
    [Fact]
    public void EmulatorDump_MatchesFallbackCopy()
    {
        var live = FromEmulator();
        if (live != null) Assert.Equal(Fallback, live);
    }

    /// <summary>ทุก payload จาก emulator: flags 0x1E, ช่วงค่าปกติตาม emulator, ระดับ ปกติ, user 1, status 0</summary>
    [Fact]
    public void Parse_AllEmulatorPayloads()
    {
        var ps = Payloads;
        Assert.Equal(8, ps.Length);
        for (int k = 0; k < ps.Length; k++)
        {
            var b = BpParser.FromHex(ps[k]);
            Assert.Equal(0x1E, b[0]);
            var r = BpParser.Parse(b);
            Assert.InRange(r.Systolic!.Value, 108, 118); Assert.InRange(r.Diastolic!.Value, 68, 78); Assert.InRange(r.Pulse!.Value, 62, 76);
            Assert.Equal(Math.Round(r.Diastolic.Value + (r.Systolic.Value - r.Diastolic.Value) / 3), r.Map);
            Assert.Equal(new DateTime(2026, 11, 1 + k / 3, 7 + (k % 3) * 6, 30, 0), r.Timestamp);
            Assert.Equal(1, r.UserId); Assert.Equal(0, r.Status);
            Assert.Equal(1, BpLevels.Level(r.Systolic, r.Diastolic));
        }
    }

    /// <summary>ไปป์ไลน์เต็ม: parse → SQLite (ISO 8601 + offset) → กันซ้ำ → จัดกลุ่ม 3 วัน (3/3/2)</summary>
    [Fact]
    public void Pipeline_StoreAndGroupByDay()
    {
        var db = Path.Combine(Path.GetTempPath(), "omronbp_test_" + Guid.NewGuid().ToString("N") + ".db");
        var store = new ReadingStore(db);
        foreach (var h in Payloads) Assert.True(store.Save(BpParser.Parse(BpParser.FromHex(h)), "HEM-7600T"));
        foreach (var h in Payloads) Assert.False(store.Save(BpParser.Parse(BpParser.FromHex(h))));   // ส่งซ้ำตอน reconnect
        var all = store.All();
        Assert.Equal(8, all.Count);
        Assert.Matches(@"^2026-11-03T13:30:00[+-]\d\d:\d\d$", ReadingStore.ToIso(all[0].MeasuredAt));
        var groups = ReadingStore.GroupByDay(all);
        Assert.Equal(new[] { 2, 3, 3 }, groups.Select(g => g.Items.Count));
        Assert.StartsWith("03/11/2026 · 2 ครั้ง · เฉลี่ย ", groups[0].Header);
    }
}
