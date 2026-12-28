#include "languages.h"

namespace verqis::setup {

namespace {

constexpr Language kLanguages[] = {
    {L".", 1033, L"English", L"FLAG_GB"},
    {L"1049", 1049, L"Русский", L"FLAG_RU"},
    {L"1058", 1058, L"Українська", L"FLAG_UA"},
    {L"1031", 1031, L"Deutsch", L"FLAG_DE"},
    {L"1036", 1036, L"Français", L"FLAG_FR"},
    {L"1034", 1034, L"Español", L"FLAG_ES"},
    {L"1046", 1046, L"Português", L"FLAG_BR"},
    {L"1045", 1045, L"Polski", L"FLAG_PL"},
    {L"1055", 1055, L"Türkçe", L"FLAG_TR"},
    {L"1057", 1057, L"Bahasa Indonesia", L"FLAG_ID"},
    {L"1066", 1066, L"Tiếng Việt", L"FLAG_VN"},
    {L"2052", 2052, L"中文", L"FLAG_CN"},
    {L"1041", 1041, L"日本語", L"FLAG_JP"},
    {L"1042", 1042, L"한국어", L"FLAG_KR"},
    {L"1081", 1081, L"हिन्दी", L"FLAG_IN"},
    {L"1025", 1025, L"العربية", L"FLAG_SA"},
    {L"1065", 1065, L"فارسی", L"FLAG_IR"},
    {L"1056", 1056, L"اردو", L"FLAG_PK"},
    {L"1109", 1109, L"မြန်မာ", L"FLAG_MM"},
};

}  // namespace

std::span<const Language> Languages() {
  return kLanguages;
}

const Language& LanguageOf(LANGID id) {
  for (const Language& language : kLanguages) {
    if (language.id == id) {
      return language;
    }
  }
  return kLanguages[0];
}

}  // namespace verqis::setup
