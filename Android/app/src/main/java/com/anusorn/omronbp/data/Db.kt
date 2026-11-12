/*
 * Omron HEM-7600T blood pressure reader for Android (package com.anusorn.omronbp).
 * Testing is done via virtual Bluetooth with the emulator in "emulator HEM7600T/android-emulator"
 * (a second phone advertising service 0x1810 and indicating 0x2A35), not with a real monitor.
 */
package com.anusorn.omronbp.data

import android.content.Context
import androidx.room.Dao
import androidx.room.Database
import androidx.room.Entity
import androidx.room.Index
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.PrimaryKey
import androidx.room.Query
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase
import com.anusorn.omronbp.core.ReadingMigrations
import kotlinx.coroutines.flow.Flow

/**
 * One stored reading. Dates are ISO 8601 strings with offset (BPDate.store).
 * Device columns were added in version 2; older rows keep nulls (shown as ไม่ทราบ).
 * The unique key includes [deviceAddress] so the same timestamp from two monitors is not merged.
 */
@Entity(
    tableName = "readings",
    indices = [Index(value = ["measuredAt", "systolic", "diastolic", "deviceAddress"], unique = true)],
)
data class ReadingEntity(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val measuredAt: String,
    val receivedAt: String,
    val systolic: Double?,
    val diastolic: Double?,
    val map: Double?,
    val pulse: Double?,
    val userId: Int?,
    val status: Int?,
    val deviceName: String? = null,
    val deviceModel: String? = null,
    val deviceAddress: String? = null,
)

/** Data access for readings. */
@Dao
interface ReadingDao {
    /** Inserts a reading, ignoring duplicates (same time + values + device). */
    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insert(r: ReadingEntity): Long

    /** Observes all readings, newest first. */
    @Query("SELECT * FROM readings ORDER BY measuredAt DESC")
    fun all(): Flow<List<ReadingEntity>>

    /** Number of stored rows, used to confirm a migration kept existing data. */
    @Query("SELECT COUNT(*) FROM readings")
    suspend fun count(): Long
}

/**
 * v1 → v2: add device columns and widen the unique index. Existing rows are kept;
 * their new columns stay null. Destructive fallback is intentionally not registered.
 */
val MIGRATION_1_2: Migration = object : Migration(ReadingMigrations.FROM, ReadingMigrations.TO) {
    /** Applies the additive SQL from [ReadingMigrations.SQL_1_2]. */
    override fun migrate(db: SupportSQLiteDatabase) {
        ReadingMigrations.SQL_1_2.forEach { db.execSQL(it) }
    }
}

/** Room database holder. */
@Database(entities = [ReadingEntity::class], version = 2, exportSchema = false)
abstract class AppDb : RoomDatabase() {
    /** Returns the reading DAO. */
    abstract fun readings(): ReadingDao

    companion object {
        @Volatile private var inst: AppDb? = null

        /** Returns the singleton database, running [MIGRATION_1_2] when opening a v1 file. */
        fun get(ctx: Context): AppDb = inst ?: synchronized(this) {
            inst ?: Room.databaseBuilder(ctx.applicationContext, AppDb::class.java, "omron_bp.db")
                .addMigrations(MIGRATION_1_2)
                .build()
                .also { inst = it }
        }
    }
}
