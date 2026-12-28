/// In picker order. A test holds this list to
/// `AppLocalizations.supportedLocales`.
enum AppLanguage {
  system(null, null, null, null),
  arabic('ar', 'eg', 'العربية', 'Arabic'),
  german('de', 'de', 'Deutsch', 'German'),
  english('en', 'gb', 'English', 'English'),
  spanish('es', 'es', 'Español', 'Spanish'),
  persian('fa', 'ir', 'فارسی', 'Persian'),
  french('fr', 'fr', 'Français', 'French'),
  hindi('hi', 'in', 'हिन्दी', 'Hindi'),
  indonesian('id', 'id', 'Bahasa Indonesia', 'Indonesian'),
  japanese('ja', 'jp', '日本語', 'Japanese'),
  korean('ko', 'kr', '한국어', 'Korean'),
  burmese('my', 'mm', 'မြန်မာ', 'Burmese'),
  polish('pl', 'pl', 'Polski', 'Polish'),
  portuguese('pt', 'pt', 'Português', 'Portuguese'),
  russian('ru', 'ru', 'Русский', 'Russian'),
  turkish('tr', 'tr', 'Türkçe', 'Turkish'),
  ukrainian('uk', 'ua', 'Українська', 'Ukrainian'),
  urdu('ur', 'pk', 'اردو', 'Urdu'),
  vietnamese('vi', 'vn', 'Tiếng Việt', 'Vietnamese'),
  chinese('zh', 'cn', '中文', 'Chinese');

  const AppLanguage(
    this.languageCode,
    this.flag,
    this.endonym,
    this.englishName,
  );

  /// Null follows the system. A code, not a `Locale`: the console binary has no
  /// widgets.
  final String? languageCode;

  /// Null for the system. The pairing follows the original's
  /// `client/translations/`.
  final String? flag;

  /// Null for the system, a constant because it reads the same in every locale.
  final String? endonym;

  /// So the picker can be searched by someone who cannot type the endonym.
  final String? englishName;

  /// [system] for null and for an unknown code.
  static AppLanguage ofCode(String? code) => values.firstWhere(
    (language) => language.languageCode == code,
    orElse: () => system,
  );

  /// Its own name, its English name, the language code or its flag's country.
  bool matches(String needle) {
    if (needle.isEmpty) return true;
    return [
      endonym,
      englishName,
      languageCode,
      flag,
    ].any((value) => value != null && value.toLowerCase().contains(needle));
  }
}
