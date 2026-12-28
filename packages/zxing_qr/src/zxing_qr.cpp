// SPDX-License-Identifier: Apache-2.0

#include "zxing_qr.h"

#include "ReadBarcode.h"

#include <cstdlib>
#include <cstring>
#include <exception>
#include <string>
#include <vector>

extern "C" ZXING_QR_EXPORT uint8_t* zxing_qr_read(const uint8_t* luminance, int32_t width, int32_t height,
												  int32_t row_stride, int32_t max_codes)
{
	try {
		const ZXing::ImageView image(luminance, width, height, ZXing::ImageFormat::Lum, row_stride);
		const auto options = ZXing::ReaderOptions()
								 .setFormats(ZXing::BarcodeFormat::QRCode)
								 .setTryHarder(true)
								 .setTryRotate(true)
								 .setTryInvert(true)
								 .setTryDownscale(true)
								 .setTextMode(ZXing::TextMode::Plain)
								 .setCharacterSet(ZXing::CharacterSet::UTF8)
								 .setMaxNumberOfSymbols(static_cast<uint8_t>(max_codes));

		std::vector<std::string> texts;
		size_t size = sizeof(int32_t);
		for (const auto& barcode : ZXing::ReadBarcodes(image, options)) {
			if (!barcode.isValid())
				continue;
			texts.push_back(barcode.text());
			size += sizeof(int32_t) + texts.back().size();
		}

		auto* out = static_cast<uint8_t*>(std::malloc(size));
		if (out == nullptr)
			return nullptr;
		uint8_t* cursor = out;
		const auto put = [&cursor](int32_t value) {
			std::memcpy(cursor, &value, sizeof(value));
			cursor += sizeof(value);
		};
		put(static_cast<int32_t>(texts.size()));
		for (const auto& text : texts) {
			put(static_cast<int32_t>(text.size()));
			std::memcpy(cursor, text.data(), text.size());
			cursor += text.size();
		}
		return out;
	} catch (const std::exception&) {
		return nullptr;
	}
}

extern "C" ZXING_QR_EXPORT void zxing_qr_free(uint8_t* result)
{
	std::free(result);
}
