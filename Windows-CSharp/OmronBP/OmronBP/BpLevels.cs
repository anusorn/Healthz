// ทดสอบผ่าน virtual Bluetooth ด้วย emulator HEM7600T ("emulator HEM7600T/omron_emulator.py":
// โหมด BLE จริงผ่าน bless และโหมด --dump สำหรับ unit test โดยไม่ใช้ Bluetooth)
// BpLevels: จัดระดับความดันและสี (เหมือน LEVELS / bp_level ใน Python)
namespace OmronBP;

public static class BpLevels
{
    /// <summary>ชื่อระดับและสี: 0 ต่ำ, 1 ปกติ, 2 ค่อนข้างสูง, 3 สูง</summary>
    public static readonly (string Name, string Color)[] Levels =
    {
        ("ต่ำ", "#3498db"), ("ปกติ", "#2ecc71"), ("ค่อนข้างสูง", "#f39c12"), ("สูง", "#e74c3c"),
    };

    /// <summary>คืนดัชนีระดับ: ≥140/90 สูง, ≥120/80 ค่อนข้างสูง, &lt;90/60 ต่ำ, นอกนั้นปกติ</summary>
    public static int Level(double? sys, double? dia)
    {
        double s = sys ?? 0, d = dia ?? 0;
        if (s >= 140 || d >= 90) return 3;
        if (s >= 120 || d >= 80) return 2;
        if ((s != 0 && s < 90) || (d != 0 && d < 60)) return 0;
        return 1;
    }
}
