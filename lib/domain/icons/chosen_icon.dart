import 'package:meta/meta.dart';

/// What a server is for, or where it is.
sealed class ChosenIcon {
  const ChosenIcon();

  static const ChosenIcon fallback = SymbolIcon(IconSymbol.server);

  /// A flag is prefixed: `is` is Iceland and could be a symbol name.
  String get storedValue;

  /// Null for anything unknown, so a newer build's icon never becomes another.
  static ChosenIcon? parse(String? value) {
    if (value == null || value.isEmpty) return null;
    if (value.startsWith(_imagePrefix)) {
      final digest = value.substring(_imagePrefix.length);
      return _digest.hasMatch(digest) ? PictureIcon(digest) : null;
    }
    if (value.startsWith(_flagPrefix)) {
      final code = value.substring(_flagPrefix.length).toLowerCase();
      return _countryCode.hasMatch(code) ? FlagIcon(code) : null;
    }
    for (final symbol in IconSymbol.values) {
      if (symbol.name == value) return SymbolIcon(symbol);
    }
    return null;
  }
}

const String _flagPrefix = 'flag:';
const String _imagePrefix = 'image:';
final RegExp _digest = RegExp(r'^[0-9a-f]{64}$');
final RegExp _countryCode = RegExp(r'^[a-z]{2}$');

/// Named by meaning, not drawing, so the icon set can be replaced.
enum IconSymbol {
  server,
  globe,
  shield,
  home,
  work,
  cloud,
  fast,
  play,
  desktop,
  mobile,
  laptop,
  tablet,
  computer,
  tv,
  console,
  watch,
  router,
  nas,
  printer,
  camera,
  speaker,
  headphones,
  lamp,
  car,
  rocket,
  anchor,
  compass,
  satellite,
  lock,
  star,
  office,
  study,
  bank,
  family,
  video,
  music,
  news,
  chat,
  storage,
  network,
  travel,
  nature,
  night,
  day,
  fire,
  frost,
  shopping,
  mail,
  code,
  finance,
  user,
  child,
  pet,
  guest,
  heart,
  robot,
  coffee,
  sport,
  gift,
  trophy,
}

@immutable
final class SymbolIcon extends ChosenIcon {
  const SymbolIcon(this.symbol);

  final IconSymbol symbol;

  @override
  String get storedValue => symbol.name;

  @override
  bool operator ==(Object other) =>
      other is SymbolIcon && other.symbol == symbol;

  @override
  int get hashCode => symbol.hashCode;
}

/// [countryCode] is lowercase ISO 3166-1 alpha-2, also the flag asset's name.
@immutable
final class FlagIcon extends ChosenIcon {
  const FlagIcon(this.countryCode);

  final String countryCode;

  @override
  String get storedValue => '$_flagPrefix$countryCode';

  @override
  bool operator ==(Object other) =>
      other is FlagIcon && other.countryCode == countryCode;

  @override
  int get hashCode => countryCode.hashCode;
}

/// The flag a name starts with, as `🇩🇪 Frankfurt` does.
FlagIcon? flagOfName(String name) {
  final runes = name.trimLeft().runes.take(2).toList();
  if (runes.length < 2) return null;
  const first = 0x1F1E6;
  const last = 0x1F1FF;
  if (runes.any((rune) => rune < first || rune > last)) return null;
  return FlagIcon(
    String.fromCharCodes([for (final rune in runes) rune - first + 0x61]),
  );
}

/// The digest of every picture among [icons], once each.
Set<String> picturesAmong(Iterable<ChosenIcon?> icons) => {
  for (final icon in icons)
    if (icon case PictureIcon(:final digest)) digest,
};

/// A picture of the user's own, named by the SHA-256 of the stored PNG.
@immutable
final class PictureIcon extends ChosenIcon {
  const PictureIcon(this.digest);

  final String digest;

  @override
  String get storedValue => '$_imagePrefix$digest';

  @override
  bool operator ==(Object other) =>
      other is PictureIcon && other.digest == digest;

  @override
  int get hashCode => digest.hashCode;
}
