// Pure Kotlin/JVM core (no Android SDK needed): parser, levels, dates, day layout, zoom, Sheets mapping.
// Run: gradle :core:test   (the future Compose app module will depend on this module)
plugins {
    kotlin("jvm") version "2.2.21"
}

repositories { mavenCentral() }

dependencies {
    testImplementation(platform("org.junit:junit-bom:5.11.3"))
    testImplementation("org.junit.jupiter:junit-jupiter")
    testImplementation("org.junit.jupiter:junit-jupiter-params")
    testRuntimeOnly("org.junit.platform:junit-platform-launcher")
}

kotlin { jvmToolchain(17) }

tasks.test { useJUnitPlatform() }
