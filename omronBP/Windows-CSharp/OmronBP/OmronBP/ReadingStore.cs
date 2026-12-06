// ทดสอบผ่าน virtual Bluetooth ด้วย emulator HEM7600T ("emulator HEM7600T/omron_emulator.py":
// โหมด BLE จริงผ่าน bless และโหมด --dump สำหรับ unit test โดยไม่ใช้ Bluetooth)
// ReadingStore: เก็บค่าลง SQLite (Microsoft.Data.Sqlite) วันที่เป็น ISO 8601 พร้อม offset
using System.Globalization;
using Microsoft.Data.Sqlite;

namespace OmronBP;

/// <summary>แถวที่อ่านกลับจากฐานข้อมูล</summary>
public sealed record StoredReading(long Id, DateTimeOffset MeasuredAt, double? Systolic, double? Diastolic,
                                   double? Pulse, int? Status, string DeviceModel);

/// <summary>กลุ่มรายวันสำหรับหัวข้อในรายการประวัติ (วันที่ จำนวน ค่าเฉลี่ย)</summary>
public sealed record DayGroup(DateOnly Day, IReadOnlyList<StoredReading> Items)
{
    /// <summary>ข้อความหัวกลุ่ม เช่น "01/11/2026 · 3 ครั้ง · เฉลี่ย 112/72"</summary>
    public string Header => $"{Day:dd/MM/yyyy} · {Items.Count} ครั้ง · เฉลี่ย " +
        $"{Math.Round(Items.Average(r => r.Systolic ?? 0))}/{Math.Round(Items.Average(r => r.Diastolic ?? 0))}";
}

public sealed class ReadingStore
{
    private readonly string _cs;

    /// <summary>เปิด/สร้างฐานข้อมูลที่ path และสร้างตารางถ้ายังไม่มี</summary>
    public ReadingStore(string path)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path))!);
        _cs = new SqliteConnectionStringBuilder { DataSource = path, Pooling = false }.ToString();
        using var c = Open();
        Exec(c, @"CREATE TABLE IF NOT EXISTS readings(id INTEGER PRIMARY KEY AUTOINCREMENT,
                  measured_at TEXT NOT NULL, received_at TEXT NOT NULL, systolic REAL, diastolic REAL, map REAL,
                  pulse REAL, user_id INTEGER, status INTEGER, device_model TEXT,
                  UNIQUE(measured_at, systolic, diastolic))");
    }

    /// <summary>ตำแหน่งฐานข้อมูลเริ่มต้น: %LOCALAPPDATA%\OmronBP\bp_readings.db</summary>
    public static string DefaultPath => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OmronBP", "bp_readings.db");

    /// <summary>แปลงเวลาเป็น ISO 8601 พร้อม offset (เช่น 2026-11-01T07:30:00+07:00)</summary>
    public static string ToIso(DateTimeOffset t) => t.ToString("yyyy-MM-dd'T'HH:mm:sszzz", CultureInfo.InvariantCulture);

    /// <summary>บันทึกค่า; คืน false ถ้าซ้ำ (เครื่องส่งค่าเก่าซ้ำตอนเชื่อมต่อใหม่)</summary>
    public bool Save(BpReading r, string deviceModel = "HEM-7600T", DateTimeOffset? now = null)
    {
        var recv = now ?? DateTimeOffset.Now;
        // timestamp จากเครื่องเป็นเวลาท้องถิ่น -> ใส่ offset ของเครื่อง PC
        var measured = r.Timestamp is DateTime t ? new DateTimeOffset(t, TimeZoneInfo.Local.GetUtcOffset(t)) : recv;
        using var c = Open();
        using var cmd = c.CreateCommand();
        cmd.CommandText = @"INSERT OR IGNORE INTO readings(measured_at, received_at, systolic, diastolic, map, pulse,
                            user_id, status, device_model) VALUES(@m,@r,@s,@d,@mp,@p,@u,@st,@dm)";
        cmd.Parameters.AddWithValue("@m", ToIso(measured));
        cmd.Parameters.AddWithValue("@r", ToIso(recv));
        cmd.Parameters.AddWithValue("@s", (object?)r.Systolic ?? DBNull.Value);
        cmd.Parameters.AddWithValue("@d", (object?)r.Diastolic ?? DBNull.Value);
        cmd.Parameters.AddWithValue("@mp", (object?)r.Map ?? DBNull.Value);
        cmd.Parameters.AddWithValue("@p", (object?)r.Pulse ?? DBNull.Value);
        cmd.Parameters.AddWithValue("@u", (object?)r.UserId ?? DBNull.Value);
        cmd.Parameters.AddWithValue("@st", (object?)r.Status ?? DBNull.Value);
        cmd.Parameters.AddWithValue("@dm", deviceModel);
        return cmd.ExecuteNonQuery() == 1;
    }

    /// <summary>อ่านทุกแถว เรียงจากใหม่ไปเก่า</summary>
    public List<StoredReading> All()
    {
        using var c = Open();
        using var cmd = c.CreateCommand();
        cmd.CommandText = "SELECT id, measured_at, systolic, diastolic, pulse, status, device_model FROM readings ORDER BY measured_at DESC";
        using var rd = cmd.ExecuteReader();
        var list = new List<StoredReading>();
        while (rd.Read())
            list.Add(new StoredReading(rd.GetInt64(0), DateTimeOffset.Parse(rd.GetString(1), CultureInfo.InvariantCulture),
                N(rd, 2), N(rd, 3), N(rd, 4), rd.IsDBNull(5) ? null : rd.GetInt32(5), rd.IsDBNull(6) ? "" : rd.GetString(6)));
        return list;
    }

    /// <summary>จัดกลุ่มตามวัน (วันใหม่ก่อน) สำหรับรายการประวัติ</summary>
    public static List<DayGroup> GroupByDay(IEnumerable<StoredReading> rows) =>
        rows.GroupBy(r => DateOnly.FromDateTime(r.MeasuredAt.DateTime))
            .OrderByDescending(g => g.Key)
            .Select(g => new DayGroup(g.Key, g.OrderByDescending(r => r.MeasuredAt).ToList())).ToList();

    /// <summary>อ่านค่า REAL ที่อาจเป็น NULL</summary>
    private static double? N(SqliteDataReader r, int i) => r.IsDBNull(i) ? null : r.GetDouble(i);

    /// <summary>เปิดการเชื่อมต่อใหม่</summary>
    private SqliteConnection Open() { var c = new SqliteConnection(_cs); c.Open(); return c; }

    /// <summary>รันคำสั่ง SQL ที่ไม่คืนค่า</summary>
    private static void Exec(SqliteConnection c, string sql) { using var cmd = c.CreateCommand(); cmd.CommandText = sql; cmd.ExecuteNonQuery(); }
}
