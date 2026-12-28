# zxing-cpp, the QR reader only

Copied from the `v3.1.1` tag of https://github.com/zxing-cpp/zxing-cpp (released
2026-07-29): `core/src` minus the writers, `libzint` and every format but QR.
`src/Version.h` stands for what CMake would configure from `core/Version.h.in`.
The files are otherwise unchanged; `hook/build.dart` compiles all of them.
