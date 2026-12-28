// SPDX-License-Identifier: Apache-2.0

#pragma once

#include <stdint.h>

#if defined(_WIN32)
#define ZXING_QR_EXPORT __declspec(dllexport)
#else
#define ZXING_QR_EXPORT __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

// Null on failure. Otherwise native-endian int32 count, then per code an int32
// length and that many UTF-8 bytes. Release it with zxing_qr_free.
ZXING_QR_EXPORT uint8_t* zxing_qr_read(const uint8_t* luminance, int32_t width, int32_t height, int32_t row_stride,
									   int32_t max_codes);

ZXING_QR_EXPORT void zxing_qr_free(uint8_t* result);

#ifdef __cplusplus
}
#endif
