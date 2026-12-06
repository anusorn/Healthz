package com.anusorn.omronbp.core

/** Same thresholds and colours as bp_level() in the Python versions. */
enum class BPLevel(val thai: String, val hex: String) {
    LOW("ต่ำ", "#3498db"), NORMAL("ปกติ", "#2ecc71"), ELEVATED("ค่อนข้างสูง", "#f39c12"), HIGH("สูง", "#e74c3c");

    companion object {
        const val PULSE_HEX = "#95a5a6"
        fun of(systolic: Double?, diastolic: Double?): BPLevel {
            val s = systolic ?: 0.0
            val d = diastolic ?: 0.0
            return when {
                s >= 140 || d >= 90 -> HIGH
                s >= 120 || d >= 80 -> ELEVATED
                (s > 0 && s < 90) || (d > 0 && d < 60) -> LOW
                else -> NORMAL
            }
        }
    }
}
