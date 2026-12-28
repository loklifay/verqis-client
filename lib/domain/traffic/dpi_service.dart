import 'dpi_strategy.dart';

/// Services with a built-in bypass, each with its own strategy since a DPI box
/// blocks them differently. Telegram is reached by IP, so it has a relay
/// instead of one.
enum DpiService {
  youtube,
  discord;

  List<DpiServiceRule> get rules => switch (this) {
    DpiService.youtube => const [
      DpiServiceRule.zone('youtube.com'),
      DpiServiceRule.zone('youtu.be'),
      DpiServiceRule.zone('googlevideo.com'),
      DpiServiceRule.zone('ytimg.com'),
      DpiServiceRule.zone('ggpht.com'),
      DpiServiceRule.domain('youtubei.googleapis.com'),
      DpiServiceRule.domain('jnn-pa.googleapis.com'),
    ],
    DpiService.discord => const [
      DpiServiceRule.zone('discord.com'),
      DpiServiceRule.zone('discordapp.com'),
      DpiServiceRule.zone('discordapp.net'),
      DpiServiceRule.zone('discord.gg'),
      DpiServiceRule.zone('discord.media'),
      DpiServiceRule.zone('discord.dev'),
    ],
  };

  /// For Discord the datagram fake is the zero payload zapret2 sends before a
  /// voice association. [content] applies it to calls that carried no name.
  DpiStrategy get strategy => switch (this) {
    DpiService.youtube => const DpiStrategy(
      tls: DpiStream(split: ['-1'], fake: true, fakeName: 'www.google.com'),
      http: DpiStream(split: ['method+2']),
      datagram: DpiFake(
        payload: DpiFake.quicPayload,
        repeats: 2,
        on: DpiFake.quicDatagram,
      ),
    ),
    DpiService.discord => const DpiStrategy(
      tls: DpiStream(split: ['-1'], fake: true, fakeName: 'www.google.com'),
      http: DpiStream(split: ['method+2']),
      datagram: DpiFake(payload: DpiFake.zeroPayload, repeats: 2),
    ),
  };

  /// Shapes that recognise traffic no name reached, such as a voice call whose
  /// address a gateway handed out rather than DNS.
  List<DpiContentMatch> get content => switch (this) {
    DpiService.youtube => const [],
    DpiService.discord => const [DpiContentMatch.stun, DpiContentMatch.discord],
  };
}

final class DpiServiceRule {
  const DpiServiceRule.domain(this.value) : kind = 'domain';
  const DpiServiceRule.zone(this.value) : kind = 'zone';

  final String kind;
  final String value;
}

/// Named as the router spells it.
enum DpiContentMatch {
  stun,
  discord,
  quic;

  String get wire => name;
}
