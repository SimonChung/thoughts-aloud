import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thoughts_aloud/gemini_api.dart';
import 'package:thoughts_aloud/network_policy.dart';

class PendingClient extends Fake implements HttpClient {
  final opened = Completer<Uri>();
  final response = Completer<HttpClientRequest>();

  @override
  set connectionTimeout(Duration? value) {}

  @override
  Future<HttpClientRequest> openUrl(String method, Uri uri) {
    opened.complete(uri);
    return response.future;
  }

  @override
  void close({bool force = false}) {
    if (!response.isCompleted) {
      expect(force, isTrue);
      response.completeError(const SocketException('Connection closed'));
    }
  }
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  var route = 'wifi';
  late NetworkPolicy policy;
  setUp(() {
    route = 'wifi';
    messenger.setMockMethodCallHandler(networkChannel, (call) async {
      return switch (call.method) {
        'route' => route,
        'readMobileData' => false,
        _ => null,
      };
    });
    policy = NetworkPolicy();
  });
  tearDown(() => policy.dispose());

  Future<void> changeRoute(String value) async {
    route = value;
    await messenger.handlePlatformMessage(
      networkChannel.name,
      networkChannel.codec.encodeMethodCall(MethodCall('routeChanged', value)),
      null,
    );
  }

  test('Gemini blocks both endpoints on mobile data and offline before creating a client', () async {
    final api = GeminiApi(policy);
    await HttpOverrides.runZoned(
      () async {
        await changeRoute('cellular');
        await expectLater(
          api.models('test'),
          throwsA(GeminiFailure.wifiRequired),
        );
        await expectLater(
          api.title('test', defaultGeminiModel, 'test'),
          throwsA(GeminiFailure.wifiRequired),
        );
        await policy.setMobileData(true);
        await changeRoute('offline');
        await expectLater(api.models('test'), throwsA(GeminiFailure.network));
      },
      createHttpClient: (_) => fail('A blocked request opened an HTTP client'),
    );
  });

  test(
    'Gemini stops an in-flight request on Wi-Fi loss or cellular opt-out',
    () async {
      final api = GeminiApi(policy);
      Future<void> runUntilBlocked(Future<void> Function() interrupt) async {
        final client = PendingClient();
        await HttpOverrides.runZoned(() async {
          final result = expectLater(
            api.models('test'),
            throwsA(GeminiFailure.wifiRequired),
          );
          expect((await client.opened.future).path, '/v1beta/models');
          await interrupt();
          await result;
        }, createHttpClient: (_) => client);
      }

      await runUntilBlocked(() => changeRoute('cellular'));
      await policy.setMobileData(true);
      await runUntilBlocked(() => policy.setMobileData(false));
    },
  );
}
