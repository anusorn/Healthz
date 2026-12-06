package com.anusorn.omronbp.core

/**
 * BLE device identity stored with each reading so a later change of monitor is visible in history.
 * [name] is the advertised name, [model] comes from Device Information 0x2A24 when available,
 * and [address] is the BLE address used in the dedup key.
 */
data class DeviceInfo(
    val name: String? = null,
    val model: String? = null,
    val address: String? = null,
) {
    /** Short label for the UI: model and name, or [UNKNOWN] when both are missing. */
    val label: String
        get() {
            val m = model?.trim()?.takeIf { it.isNotEmpty() }
            val n = name?.trim()?.takeIf { it.isNotEmpty() }
            return when {
                m != null && n != null && !n.equals(m, ignoreCase = true) -> "$m · $n"
                m != null -> m
                n != null -> n
                else -> UNKNOWN
            }
        }

    companion object {
        const val UNKNOWN = "ไม่ทราบ"

        /**
         * Builds a [DeviceInfo] from the advertised name, an optional GATT Model Number, and the address.
         * If 0x2A24 is missing, the model is parsed from the advertised name when possible.
         */
        fun resolve(name: String?, modelFromGatt: String?, address: String?): DeviceInfo {
            val n = name?.trim()?.takeIf { it.isNotEmpty() }
            val gatt = modelFromGatt?.trim()?.trim('\u0000')?.takeIf { it.isNotEmpty() }
            val model = gatt ?: modelFromAdvertisedName(n)
            val addr = address?.trim()?.takeIf { it.isNotEmpty() }
            return DeviceInfo(n, model, addr)
        }

        /**
         * Pulls a HEM-style model (e.g. HEM-7600T) out of an advertised name such as
         * "BLESmart_HEM7600T-EMU" or "HEM-7600T". Returns null when the name has no model token.
         */
        fun modelFromAdvertisedName(name: String?): String? {
            if (name.isNullOrBlank()) return null
            val m = HEM.find(name) ?: return null
            return "HEM-" + m.groupValues[1].uppercase()
        }

        private val HEM = Regex("""HEM[-_]?(\d+[A-Za-z]*)""", RegexOption.IGNORE_CASE)
    }
}

/**
 * SQL for the Room 1→2 migration that adds device columns without destroying existing rows.
 * Old readings keep null device fields (shown as [DeviceInfo.UNKNOWN] in the UI).
 */
object ReadingMigrations {
    const val FROM = 1
    const val TO = 2
    const val OLD_INDEX = "index_readings_measuredAt_systolic_diastolic"
    const val NEW_INDEX = "index_readings_measuredAt_systolic_diastolic_deviceAddress"

    /** Statements applied in order. Never drops the readings table. */
    val SQL_1_2: List<String> = listOf(
        "ALTER TABLE readings ADD COLUMN deviceName TEXT",
        "ALTER TABLE readings ADD COLUMN deviceModel TEXT",
        "ALTER TABLE readings ADD COLUMN deviceAddress TEXT",
        "DROP INDEX IF EXISTS `$OLD_INDEX`",
        "CREATE UNIQUE INDEX IF NOT EXISTS `$NEW_INDEX` ON `readings` (`measuredAt`, `systolic`, `diastolic`, `deviceAddress`)",
    )
}
