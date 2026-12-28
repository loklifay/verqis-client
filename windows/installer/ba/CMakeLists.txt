cmake_minimum_required(VERSION 3.21)
project(verqis_setup_ui LANGUAGES CXX RC)

set(WIX_NATIVE "" CACHE PATH "Where WixToolset.BootstrapperApplicationApi and WixToolset.DUtil are unpacked")
set(VERQIS_VERSION "0.0.0" CACHE STRING "The installer version, three numbers")
set(VERQIS_ARCH "x64" CACHE STRING "x64 or arm64")

if(NOT EXISTS "${WIX_NATIVE}/bal/build/native/include/BootstrapperApplicationBase.h")
  message(FATAL_ERROR "WIX_NATIVE does not hold the unpacked WiX native packages: ${WIX_NATIVE}")
endif()

if(VERQIS_ARCH STREQUAL "arm64")
  set(WIX_PLATFORM ARM64)
else()
  set(WIX_PLATFORM x64)
endif()

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")

set(CLIENT_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../..")
set(ICON_FILE "${CLIENT_ROOT}/windows/runner/resources/app_icon.ico")
set(FONT_SANS "${CLIENT_ROOT}/assets/fonts/InterVariable.ttf")
set(FONT_MONO "${CLIENT_ROOT}/assets/fonts/JetBrainsMono-Regular.ttf")
set(LOGO_FILE "${CMAKE_CURRENT_SOURCE_DIR}/resources/logo.png")
set(MANIFEST_FILE "${CMAKE_CURRENT_SOURCE_DIR}/resources/setup.manifest")
set(RESOURCE_HEADER "${CMAKE_CURRENT_SOURCE_DIR}/src/resource.h")
string(REPLACE "." "," VERSION_COMMAS "${VERQIS_VERSION},0")
set(FLAG_RESOURCES "")
foreach(country gb ru ua de fr es br pl tr id vn cn jp kr in sa ir pk mm)
  string(TOUPPER "${country}" upper)
  string(APPEND FLAG_RESOURCES "FLAG_${upper} RCDATA \"${CLIENT_ROOT}/assets/flags/${country}.png\"\n")
endforeach()
configure_file(resources/setup.rc.in "${CMAKE_CURRENT_BINARY_DIR}/setup.rc" @ONLY)

add_executable(verqis-setup-ui WIN32
  src/application.cpp
  src/automation.cpp
  src/dots.cpp
  src/graphics.cpp
  src/languages.cpp
  src/main.cpp
  src/running.cpp
  src/status.cpp
  src/strings.cpp
  src/view.cpp
  src/window.cpp
  "${CMAKE_CURRENT_BINARY_DIR}/setup.rc"
)

target_include_directories(verqis-setup-ui PRIVATE
  src
  "${WIX_NATIVE}/bal/build/native/include"
  "${WIX_NATIVE}/dutil/build/native/include"
)

target_compile_definitions(verqis-setup-ui PRIVATE
  UNICODE
  _UNICODE
  NOMINMAX
  $<$<STREQUAL:${VERQIS_ARCH},arm64>:VERQIS_ARCH_ARM64>
)

target_compile_options(verqis-setup-ui PRIVATE
  $<$<COMPILE_LANGUAGE:CXX>:/W4 /WX /permissive- /utf-8 /EHsc /Zc:__cplusplus /wd4100>
)

# The installer starts from Downloads, so system DLLs load from System32 only.
target_link_options(verqis-setup-ui PRIVATE /DEPENDENTLOADFLAG:0x800 /MANIFEST:NO)

target_link_libraries(verqis-setup-ui PRIVATE
  "${WIX_NATIVE}/bal/build/native/v14/${WIX_PLATFORM}/balutil.lib"
  "${WIX_NATIVE}/dutil/build/native/v14/${WIX_PLATFORM}/dutil.lib"
  d2d1 dwrite windowscodecs dwmapi uiautomationcore
  msi shlwapi version rpcrt4 crypt32 wininet comctl32 ole32 oleaut32 uuid advapi32 shell32 user32 gdi32
)
