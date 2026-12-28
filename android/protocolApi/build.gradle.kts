plugins {
    id("com.android.library")
}

android {
    namespace = "io.verqis.client.protocol"
}

dependencies {
    compileOnly(project(":utils"))
    implementation("androidx.annotation:annotation:1.11.0")
    testImplementation(project(":utils"))
}
