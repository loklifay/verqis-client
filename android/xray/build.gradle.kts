plugins {
    id("com.android.library")
}

android {
    namespace = "io.verqis.client.xray"
}

dependencies {
    compileOnly(project(":utils"))
    compileOnly(project(":protocolApi"))
    implementation(project(":wireguard"))
    implementation(project(":libEngines"))
    testImplementation(project(":utils"))
    testImplementation(project(":protocolApi"))
}
