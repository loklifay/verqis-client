plugins {
    id("com.android.library")
}

android {
    namespace = "io.verqis.client.wireguard"
}

dependencies {
    compileOnly(project(":utils"))
    compileOnly(project(":protocolApi"))
    testImplementation(project(":utils"))
    testImplementation(project(":protocolApi"))
}
