plugins {
    id("com.android.library")
}

android {
    namespace = "io.verqis.client.util"

    buildFeatures {
        buildConfig = true
    }

    testOptions {
        unitTests {
            all {
                val corpus = rootProject.file("../test/core/logging/redaction_cases.json")
                it.inputs.file(corpus).withPropertyName("redactionCorpus").withPathSensitivity(PathSensitivity.NONE)
                it.systemProperty("verqis.redactionCorpus", corpus.absolutePath)
            }
        }
    }
}

dependencies {
    implementation("androidx.core:core-ktx:1.20.0")
}
