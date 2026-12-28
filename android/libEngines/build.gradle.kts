val libengines = file("libengines.aar")

require(libengines.exists()) {
    "android/libEngines/libengines.aar is missing. Run: dart run tool/build_engines.dart"
}

configurations {
    maybeCreate("default")
}

artifacts.add("default", libengines)
