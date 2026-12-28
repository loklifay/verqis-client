/// What people call a country where CLDR spells it otherwise, folded by
/// `foldForSearch`, in Russian and in English.
const Map<String, List<String>> _nicknames = {
  'ae': ['эмираты', 'uae'],
  'ba': ['bosnia and herzegovina'],
  'by': ['белоруссия', 'belorussia'],
  'ch': ['swiss'],
  'cn': ['кнр', 'prc'],
  'cz': ['czech republic'],
  'de': ['фрг'],
  'fi': ['финка', 'суоми', 'suomi'],
  'gb': ['англия', 'британия', 'шотландия', 'uk', 'england', 'britain'],
  'kg': ['кыргызстан'],
  'kr': ['южная корея'],
  'md': ['молдавия', 'moldavia'],
  'nl': ['голландия', 'holland'],
  'ru': ['рф'],
  'tr': ['turkey'],
  'us': ['сша', 'америка', 'usa', 'america'],
  'za': ['юар'],
};

/// The cities servers usually stand in, a country has no other here.
const Map<String, List<String>> _cities = {
  'ae': ['дубай', 'абу-даби', 'dubai', 'abu dhabi'],
  'am': ['ереван', 'yerevan'],
  'at': ['вена', 'vienna'],
  'au': ['сидней', 'мельбурн', 'sydney', 'melbourne'],
  'be': ['брюссель', 'brussels'],
  'bg': ['софия', 'sofia'],
  'br': ['сан-паулу', 'sao paulo'],
  'by': ['минск', 'minsk'],
  'ca': ['торонто', 'монреаль', 'ванкувер', 'toronto', 'montreal', 'vancouver'],
  'ch': ['цюрих', 'женева', 'zurich', 'geneva'],
  'cz': ['прага', 'prague'],
  'de': [
    'франкфурт', 'берлин', 'мюнхен', 'нюрнберг', 'фалькенштайн', //
    'frankfurt', 'berlin', 'munich', 'nuremberg', 'falkenstein',
  ],
  'dk': ['копенгаген', 'copenhagen'],
  'ee': ['таллин', 'tallinn'],
  'es': ['мадрид', 'барселона', 'madrid', 'barcelona'],
  'fi': ['хельсинки', 'helsinki'],
  'fr': ['париж', 'марсель', 'paris', 'marseille'],
  'gb': ['лондон', 'манчестер', 'london', 'manchester'],
  'ge': ['тбилиси', 'tbilisi'],
  'gr': ['афины', 'athens'],
  'hu': ['будапешт', 'budapest'],
  'ie': ['дублин', 'dublin'],
  'il': ['тель-авив', 'tel aviv'],
  'in': ['мумбаи', 'дели', 'mumbai', 'delhi'],
  'it': ['милан', 'рим', 'milan', 'rome'],
  'jp': ['токио', 'осака', 'tokyo', 'osaka'],
  'kr': ['сеул', 'seoul'],
  'kz': ['алматы', 'астана', 'almaty', 'astana'],
  'lt': ['вильнюс', 'vilnius'],
  'lv': ['рига', 'riga'],
  'md': ['кишинев', 'chisinau'],
  'nl': ['амстердам', 'роттердам', 'amsterdam', 'rotterdam'],
  'no': ['осло', 'oslo'],
  'pl': ['варшава', 'warsaw'],
  'pt': ['лиссабон', 'lisbon'],
  'ro': ['бухарест', 'bucharest'],
  'rs': ['белград', 'belgrade'],
  'ru': [
    'москва', 'санкт-петербург', 'питер', 'новосибирск', //
    'moscow', 'saint petersburg', 'novosibirsk',
  ],
  'se': ['стокгольм', 'stockholm'],
  'tr': ['стамбул', 'istanbul'],
  'ua': ['киев', 'kyiv', 'kiev'],
  'us': [
    'нью-йорк', 'лос-анджелес', 'майами', 'чикаго', 'даллас', 'сиэтл', //
    'new york', 'los angeles', 'miami', 'chicago', 'dallas', 'seattle',
    'ashburn',
  ],
};

/// Shorter ones have to be typed whole, or a letter or two would open half
/// the countries.
const int _shortestStart = 3;

final RegExp _parts = RegExp('[ -]');

/// Whether [needle], folded, starts a word people call country [code] by.
bool isCountryNickname(String code, String needle) =>
    _begins(_nicknames[code], needle);

/// Whether [needle], folded, starts the name of a city of country [code].
bool isCityOf(String code, String needle) => _begins(_cities[code], needle);

bool _begins(List<String>? names, String needle) =>
    names != null &&
    names.any(
      (name) =>
          name == needle ||
          (needle.length >= _shortestStart &&
              (name.startsWith(needle) ||
                  name.split(_parts).any((part) => part.startsWith(needle)))),
    );
