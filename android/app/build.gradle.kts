import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.serialization")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

/**
 * The key a release is signed with, and the sentence saying what is missing when there is none.
 * A release signed with the debug key can never be published, so an absent key is a failure.
 */
class ReleaseSigning(val keys: SigningKeys?, val problem: String?)

class SigningKeys(
    val store: File,
    val storePassword: String,
    val alias: String,
    val keyPassword: String
)

/**
 * The environment the passwords are read from, not `key.properties`, which a diff shows.
 * A PKCS12 store has a single password, so the key falls back to the store's.
 */
val storePasswordVariable = "VERQIS_STORE_PASSWORD"
val keyPasswordVariable = "VERQIS_KEY_PASSWORD"

/**
 * The file beside the three repositories a password may be kept in instead of
 * being set for every shell: `NAME=value` lines, `#` comments, quotes stripped.
 *
 * It is outside all three checkouts, so nothing here can commit it.
 */
val secretsFile: File = rootProject.file("../../.env")

fun secret(name: String): String? {
    val set = System.getenv(name)
    if (!set.isNullOrBlank()) return set
    if (!secretsFile.exists()) return null
    return secretsFile.readLines().firstNotNullOfOrNull { line ->
        val trimmed = line.trim()
        val separator = trimmed.indexOf('=')
        if (trimmed.startsWith("#") || separator <= 0) return@firstNotNullOfOrNull null
        if (trimmed.take(separator).trim() != name) return@firstNotNullOfOrNull null
        trimmed.drop(separator + 1).trim().trim('"', '\'').ifBlank { null }
    }
}

fun readReleaseSigning(file: File): ReleaseSigning {
    if (!file.exists()) {
        return ReleaseSigning(
            null,
            """
            Release builds are not signed with the debug key.
            Run `dart run tool/make_release_key.dart` once, or copy
            android/key.properties.example to ${file.path} and fill it in;
            the keystore it points at belongs outside this repository.
            """.trimIndent()
        )
    }
    val properties = Properties()
    file.inputStream().use(properties::load)
    val missing = listOf("storeFile", "keyAlias")
        .filter { properties.getProperty(it).isNullOrBlank() }
    if (missing.isNotEmpty()) {
        return ReleaseSigning(null, "${file.path} has no ${missing.joinToString(", ")}.")
    }
    val store = rootProject.file(properties.getProperty("storeFile"))
    if (!store.exists()) {
        return ReleaseSigning(
            null,
            "${file.path} points storeFile at ${store.path}, which is not there."
        )
    }
    val storePassword = secret(storePasswordVariable)
    if (storePassword.isNullOrBlank()) {
        return ReleaseSigning(
            null,
            "No $storePasswordVariable, and it holds the password of ${store.name}. " +
                "Set it in this shell, or put it in ${secretsFile.path} as " +
                "$storePasswordVariable=…"
        )
    }
    val keyPassword = secret(keyPasswordVariable)
    return ReleaseSigning(
        SigningKeys(
            store,
            storePassword,
            properties.getProperty("keyAlias"),
            if (keyPassword.isNullOrBlank()) storePassword else keyPassword
        ),
        null
    )
}

/**
 * The number Android orders updates by, taken from the release date of the version name:
 * `2026.9.8` becomes `20260908`. It survives `--split-per-abi`, which adds 1000, 2000 or 4000
 * for the ABI, as no carry into the tens digit of a month leaves a valid date.
 */
fun calendarVersionCode(versionName: String): Int {
    val fields = versionName.split(".")
    val parts = fields.mapNotNull { it.toIntOrNull() }
    val calendar = fields.size == 3 && parts.size == 3 &&
        parts[0] in 2000..2999 && parts[1] in 1..12 && parts[2] in 1..31
    if (!calendar) {
        throw GradleException(
            "version in pubspec.yaml reads $versionName, and it has to read " +
                "YYYY.M.D for the version code to be the release date. " +
                "Run: dart run tool/gen_version.dart --stamp"
        )
    }
    return parts[0] * 10000 + parts[1] * 100 + parts[2]
}

val releaseSigning = readReleaseSigning(rootProject.file("key.properties"))

android {
    namespace = "io.verqis.client"
    compileSdk = providers.gradleProperty("verqis.compileSdk").get().toInt()
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.verqis.client"
        minSdk = providers.gradleProperty("verqis.minSdk").get().toInt()
        targetSdk = providers.gradleProperty("verqis.targetSdk").get().toInt()
        // The release date, as the build number counts installers of one day.
        versionCode = calendarVersionCode(flutter.versionName)
        versionName = flutter.versionName
        manifestPlaceholders["appLabel"] = "Verqis"
    }

    signingConfigs {
        val keys = releaseSigning.keys
        if (keys != null) {
            create("release") {
                storeFile = keys.store
                storePassword = keys.storePassword
                keyAlias = keys.alias
                keyPassword = keys.keyPassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release")
        }
        debug {
            applicationIdSuffix = ".debug"
            manifestPlaceholders["appLabel"] = "Verqis Debug"
        }
    }

    testOptions {
        unitTests {
            isIncludeAndroidResources = true
        }
    }

    bundle {
        // The language is chosen inside the app.
        language {
            enableSplit = false
        }
    }
}

releaseSigning.problem?.let { problem ->
    gradle.taskGraph.whenReady {
        val signs = allTasks.any {
            it.name == "packageRelease" || it.name == "packageReleaseBundle"
        }
        if (signs) throw GradleException(problem)
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// The Flutter plugin copies assets into the directory the unit tests package, with no declared order.
tasks.configureEach {
    if (name.startsWith("package") && name.endsWith("UnitTestForUnitTest")) {
        dependsOn("copyFlutterAssets" + name.removePrefix("package").removeSuffix("UnitTestForUnitTest"))
    }
}

dependencies {
    implementation(project(":utils"))
    implementation(project(":protocolApi"))
    implementation(project(":wireguard"))
    implementation(project(":awg"))
    implementation(project(":xray"))
    implementation(project(":ikev2"))
    implementation("androidx.core:core-ktx:1.20.0")
    implementation("androidx.activity:activity-ktx:1.13.1")
    implementation("androidx.datastore:datastore:1.3.0")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-protobuf:1.13.0")
}
