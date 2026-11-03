/*
 * Omron HEM-7600T blood pressure reader for Android (package com.anusorn.omronbp).
 * Testing is done via virtual Bluetooth with the emulator in "emulator HEM7600T/android-emulator"
 * (a second phone advertising service 0x1810 and indicating 0x2A35), not with a real monitor.
 */
package com.anusorn.omronbp.data

import android.content.Context
import androidx.room.*
import kotlinx.coroutines.flow.Flow

/** One stored reading. Dates are ISO 8601 strings with offset (BPDate.store). */
@Entity(tableName = "readings", indices = [Index(value = ["measuredAt", "systolic", "diastolic"], unique = true)])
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
)

/** Data access for readings. */
@Dao
interface ReadingDao {
    /** Inserts a reading, ignoring duplicates (same time + values). */
    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insert(r: ReadingEntity): Long

    /** Observes all readings, newest first. */
    @Query("SELECT * FROM readings ORDER BY measuredAt DESC")
    fun all(): Flow<List<ReadingEntity>>
}

/** Room database holder. */
@Database(entities = [ReadingEntity::class], version = 1, exportSchema = false)
abstract class AppDb : RoomDatabase() {
    /** Returns the reading DAO. */
    abstract fun readings(): ReadingDao

    companion object {
        @Volatile private var inst: AppDb? = null

        /** Returns the singleton database. */
        fun get(ctx: Context): AppDb = inst ?: synchronized(this) {
            inst ?: Room.databaseBuilder(ctx.applicationContext, AppDb::class.java, "omron_bp.db").build().also { inst = it }
        }
    }
}
