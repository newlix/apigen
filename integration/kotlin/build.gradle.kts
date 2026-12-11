plugins {
    kotlin("jvm") version "2.4.10"
    kotlin("plugin.serialization") version "2.4.10"
}

repositories {
    mavenCentral()
}

dependencies {
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.11.0")
    testImplementation("junit:junit:4.13.2")
}

kotlin {
    jvmToolchain(21)
    // the generated file and the wire tests compile with no warning, as an app's gate would have them; no
    // explicitApi(): the file is an app module's, where a written `public` is itself a warning
    compilerOptions {
        allWarningsAsErrors = true
        extraWarnings = true
    }
}
