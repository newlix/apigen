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
    // no explicitApi(): the generated file is an app module's, where a written `public` is itself a warning
    compilerOptions {
        allWarningsAsErrors = true
        extraWarnings = true
    }
}
