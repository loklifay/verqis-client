#ifndef RUNNER_CHANNEL_ARGUMENTS_H_
#define RUNNER_CHANNEL_ARGUMENTS_H_

#include <flutter/encodable_value.h>

#include <cstdint>
#include <optional>
#include <string>

// A missing value or one of another type is the default, never an error.
namespace channel_arguments {

inline const flutter::EncodableMap& Of(
    const flutter::EncodableValue* arguments) {
  static const flutter::EncodableMap kNone;
  const auto* map = arguments == nullptr
                        ? nullptr
                        : std::get_if<flutter::EncodableMap>(arguments);
  return map == nullptr ? kNone : *map;
}

inline const flutter::EncodableValue* Find(
    const flutter::EncodableMap& arguments, const char* name) {
  const auto found = arguments.find(flutter::EncodableValue(name));
  return found == arguments.end() ? nullptr : &found->second;
}

inline bool Flag(const flutter::EncodableMap& arguments, const char* name) {
  const flutter::EncodableValue* value = Find(arguments, name);
  const auto* flag = value == nullptr ? nullptr : std::get_if<bool>(value);
  return flag != nullptr && *flag;
}

inline double Number(const flutter::EncodableMap& arguments,
                     const char* name) {
  const flutter::EncodableValue* value = Find(arguments, name);
  const auto* number = value == nullptr ? nullptr : std::get_if<double>(value);
  return number == nullptr ? 0 : *number;
}

inline std::string Text(const flutter::EncodableMap& arguments,
                        const char* name) {
  const flutter::EncodableValue* value = Find(arguments, name);
  const auto* text =
      value == nullptr ? nullptr : std::get_if<std::string>(value);
  return text == nullptr ? std::string() : *text;
}

// The codec sends an int as 32 bits when it fits, as 64 otherwise.
inline std::optional<int64_t> Integer(const flutter::EncodableValue& value) {
  if (!std::holds_alternative<int32_t>(value) &&
      !std::holds_alternative<int64_t>(value)) {
    return std::nullopt;
  }
  return value.LongValue();
}

inline std::optional<int64_t> Integer(const flutter::EncodableMap& arguments,
                                      const char* name) {
  const flutter::EncodableValue* value = Find(arguments, name);
  return value == nullptr ? std::nullopt : Integer(*value);
}

}  // namespace channel_arguments

#endif  // RUNNER_CHANNEL_ARGUMENTS_H_
