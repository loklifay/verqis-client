import groovy.json.JsonSlurper

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}

// A Flutter plugin on another drive than the build directory cannot be configured by AGP.
val ownModules = subprojects.filter { it.projectDir.toPath().startsWith(rootDir.toPath()) }

// Configured before `:app` is evaluated below, which reads the lint options.
fun com.android.build.api.dsl.Lint.ownRules(module: Project) {
    lintConfig = rootProject.file("lint.xml")
    // Only an accepted baseline: lint would write a missing one during a red run.
    module.file("lint-baseline.xml").takeIf { it.exists() }?.let { baseline = it }
    warningsAsErrors = true
    abortOnError = true
    checkDependencies = false
}

ownModules.forEach { module ->
    module.plugins.withId("com.android.application") {
        module.extensions.getByType(com.android.build.api.dsl.ApplicationExtension::class.java)
            .lint { ownRules(module) }
    }
    module.plugins.withId("com.android.library") {
        module.extensions.getByType(com.android.build.api.dsl.LibraryExtension::class.java)
            .lint { ownRules(module) }
    }
}

ownModules.forEach { module ->
    module.plugins.withId("com.android.library") {
        module.extensions.configure<com.android.build.api.dsl.LibraryExtension> {
            compileSdk = providers.gradleProperty("verqis.compileSdk").get().toInt()
            defaultConfig {
                minSdk = providers.gradleProperty("verqis.minSdk").get().toInt()
            }
            compileOptions {
                sourceCompatibility = JavaVersion.VERSION_17
                targetCompatibility = JavaVersion.VERSION_17
            }
            testOptions {
                unitTests {
                    isIncludeAndroidResources = true
                }
            }
        }
        module.extensions.configure<org.jetbrains.kotlin.gradle.dsl.KotlinAndroidProjectExtension> {
            compilerOptions {
                jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
            }
        }
    }
}

ownModules.forEach { module ->
    listOf("com.android.application", "com.android.library").forEach { plugin ->
        module.plugins.withId(plugin) {
            module.dependencies {
                add("implementation", "org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
                add("testImplementation", "junit:junit:4.13.2")
                add("testImplementation", "org.robolectric:robolectric:4.18.1")
            }
        }
    }
}

ownModules.forEach { module ->
    module.tasks.withType<Test>().configureEach {
        timeout.set(java.time.Duration.ofMinutes(11))
        jvmArgs(
            "--add-opens=java.base/java.lang=ALL-UNNAMED",
            "--add-opens=java.base/java.util=ALL-UNNAMED",
            "--add-opens=java.base/java.io=ALL-UNNAMED",
            "--add-opens=java.base/java.net=ALL-UNNAMED",
            "--add-opens=java.base/java.security=ALL-UNNAMED",
            "--add-opens=java.base/java.text=ALL-UNNAMED",
            "--add-opens=java.base/jdk.internal.access=ALL-UNNAMED",
            "--add-opens=java.desktop/java.awt.font=ALL-UNNAMED",
            "--add-opens=jdk.compiler/com.sun.tools.javac.api=ALL-UNNAMED",
            "--enable-native-access=ALL-UNNAMED",
        )
    }
}

val pluginPatches = rootProject.file("plugin-patches.json")
val patchedPlugins = JsonSlurper().parse(pluginPatches) as Map<*, *>
val flutterProperties = java.util.Properties().apply {
    rootProject.file("local.properties").inputStream().use { load(it) }
}
val dartExecutable = File(
    flutterProperties.getProperty("flutter.sdk"),
    "bin/cache/dart-sdk/bin/" + if (System.getProperty("os.name").startsWith("Windows")) "dart.exe" else "dart"
)
val patchScript = rootProject.file("../tool/patch_android_plugins.dart")

subprojects {
    val specification = patchedPlugins[name] as? Map<*, *> ?: return@subprojects
    val patchKotlin = (specification["files"] as Map<*, *>).isNotEmpty()
    val upstream = project.file("src/main")
    val patched = layout.buildDirectory.dir("patched-plugin/main")
    val prepare = tasks.register<Exec>("preparePatchedPlugin") {
        inputs.files(pluginPatches, patchScript, File(upstream, "AndroidManifest.xml"))
        if (patchKotlin) inputs.dir(File(upstream, "kotlin"))
        outputs.dir(patched)
        commandLine(dartExecutable, "--disable-dart-dev", patchScript, pluginPatches,
            project.name, upstream, patched.get().asFile)
    }
    plugins.withId("com.android.library") {
        extensions.getByType(com.android.build.api.variant.LibraryAndroidComponentsExtension::class.java)
            .finalizeDsl { android ->
                check(android.namespace == specification["namespace"]) {
                    "${project.path}: namespace changed; review plugin-patches.json"
                }
                val main = android.sourceSets.getByName("main")
                main.manifest.srcFile(patched.map { it.file("AndroidManifest.xml") })
                if (patchKotlin) {
                    val directories = main.kotlin.directories
                    val original = directories.single { project.file(it) == File(upstream, "kotlin") }
                    directories.remove(original)
                    directories.add(patched.get().dir("kotlin").asFile.absolutePath)
                }
            }
        tasks.matching { it.name == "preBuild" }.configureEach { dependsOn(prepare) }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}

tasks.register("verqisTest") {
    group = "verification"
    description = "Runs the JVM tests of the modules that live in this repository."
    dependsOn(ownModules.filter { it.file("src/test").isDirectory }.map { "${it.path}:test" })
}

tasks.register("verqisLint") {
    group = "verification"
    description = "Runs Android lint over the modules that live in this repository."
    dependsOn(ownModules.filter { it.file("src/main").isDirectory }.map { "${it.path}:lintDebug" })
}
