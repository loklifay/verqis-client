plugins {
    id("com.android.library")
}

android {
    namespace = "io.verqis.client.ikev2"
}

dependencies {
    compileOnly(project(":utils"))
    compileOnly(project(":protocolApi"))
    implementation("androidx.annotation:annotation:1.11.0")
    testImplementation(project(":utils"))
    testImplementation(project(":protocolApi"))
}
