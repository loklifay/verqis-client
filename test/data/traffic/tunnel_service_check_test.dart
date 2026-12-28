import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/traffic/service_availability.dart';
import 'package:verqis_client/data/traffic/tunnel_service_check.dart';
import 'package:verqis_client/domain/traffic/route_explanation.dart';

/// The pages of an exit in Finland, by host.
const Map<String, ServiceResponse> _served = {
  'ios.chat.openai.com': (status: 403, redirect: '', body: '{"type":"dc"}'),
  'chatgpt.com': (status: 200, redirect: '', body: 'h=chatgpt.com\nloc=FI\n'),
  'claude.ai': (status: 200, redirect: '', body: 'h=claude.ai\nloc=FI\n'),
  'gemini.google.com': (status: 200, redirect: '', body: '[,2,1,200,"FIN"]'),
  'www.youtube.com': (status: 200, redirect: '', body: '{"GL":"FI"}'),
  'www.netflix.com': (
    status: 302,
    redirect: 'https://www.netflix.com/fi-en/',
    body: '',
  ),
  'accounts.spotify.com': (status: 200, redirect: '', body: ''),
};

void main() {
  late List<String> asked;

  setUp(() => asked = []);

  Future<ServiceResponse?> ask(Uri url) async {
    asked.add(url.host);
    return _served[url.host];
  }

  test('the pages are read as the check over SSH reads them', () async {
    final answers = await checkServicesThroughTunnel(
      directionsOf: (_) async => {RouteDirection.tunnel},
      ask: ask,
    );

    expect(answers, [
      (
        service: CheckedService.chatGpt,
        reach: ServiceReach.available,
        region: 'FI',
      ),
      (
        service: CheckedService.claude,
        reach: ServiceReach.available,
        region: 'FI',
      ),
      (
        service: CheckedService.gemini,
        reach: ServiceReach.available,
        region: 'FIN',
      ),
      (
        service: CheckedService.youTubePremium,
        reach: ServiceReach.available,
        region: 'FI',
      ),
      (
        service: CheckedService.netflix,
        reach: ServiceReach.available,
        region: 'FI',
      ),
      (
        service: CheckedService.spotify,
        reach: ServiceReach.available,
        region: null,
      ),
    ]);
  });

  test('a site any address of which goes past is not asked', () async {
    final answers = await checkServicesThroughTunnel(
      directionsOf: (host) async => {
        RouteDirection.tunnel,
        if (host == 'chatgpt.com') RouteDirection.bypass,
      },
      ask: ask,
    );

    expect(answers?.first, (
      service: CheckedService.chatGpt,
      reach: ServiceReach.pastTunnel,
      region: null,
    ));
    expect(asked, isNot(contains('chatgpt.com')));
    expect(asked, isNot(contains('ios.chat.openai.com')));
    expect(asked, contains('claude.ai'));
  });

  test('nothing is asked where the engine cannot say the way', () async {
    final answers = await checkServicesThroughTunnel(
      directionsOf: (_) async => null,
      ask: ask,
    );

    expect(answers, isNull);
    expect(asked, isEmpty);
  });

  test('a site that stays silent is unanswered', () async {
    final answers = await checkServicesThroughTunnel(
      directionsOf: (_) async => {RouteDirection.tunnel},
      ask: (_) async => null,
    );

    expect(answers?.map((answer) => answer.reach).toSet(), {
      ServiceReach.unanswered,
    });
  });
}
