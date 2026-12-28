plugins {
    id("com.android.library")
}

android {
    namespace = "io.verqis.client.awg"
}

dependencies {
    compileOnly(project(":utils"))
    compileOnly(project(":protocolApi"))
    implementation(project(":wireguard"))
    implementation(project(":xray"))
    implementation(project(":libEngines"))
    testImplementation(project(":utils"))
    testImplementation(project(":protocolApi"))
}
