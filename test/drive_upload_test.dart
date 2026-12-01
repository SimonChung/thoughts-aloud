import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:thoughts_aloud/sync/drive_api.dart';
import 'package:thoughts_aloud/network_policy.dart';

class TestAuthorization extends Fake
    implements GoogleSignInAuthorizationClient {
  @override
  Future<GoogleSignInClientAuthorization?> authorizationForScopes(
    List<String> scopes,
  ) async {
    expect(scopes, [driveScope]);
    return const GoogleSignInClientAuthorization(accessToken: 'local-test');
  }
}

class TestAccount extends Fake implements GoogleSignInAccount {
  @override
  final authorizationClient = TestAuthorization();
}

class LoopbackOverrides extends HttpOverrides {}

class LoopbackClient extends Fake implements HttpClient {
  LoopbackClient(this.client, this.port);
  final HttpClient client;
  final int port;

  @override
  set connectionTimeout(Duration? value) => client.connectionTimeout = value;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    expect(url.scheme, 'https');
    expect(url.host, 'www.googleapis.com');
    return client.openUrl(
      method,
      url.replace(
        scheme: 'http',
        host: InternetAddress.loopbackIPv4.address,
        port: port,
      ),
    );
  }

  @override
  void close({bool force = false}) => client.close(force: force);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  test('an interrupted Drive upload resumes at the confirmed offset and verifies the completed file', () async {
    final root = await Directory.systemTemp.createTemp('drive_upload');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var route = 'cellular';
    binding.defaultBinaryMessenger.setMockMethodCallHandler(networkChannel, (
      call,
    ) async {
      return switch (call.method) {
        'route' => route,
        'readMobileData' => false,
        _ => null,
      };
    });
    final network = NetworkPolicy();
    addTearDown(network.dispose);
    addTearDown(() async {
      await server.close(force: true);
      await root.delete(recursive: true);
    });
    const chunk = 1024 * 1024;
    final original = Uint8List.fromList(
      List.generate(chunk + 5, (i) => i % 251),
    );
    final file = await File('${root.path}/audio.wav').writeAsBytes(original);
    final stored = BytesBuilder();
    final ranges = <String>[];
    var starts = 0, retryTail = true, checksums = 0;
    const session = 'https://www.googleapis.com/resume/audio';
    server.listen((request) async {
      final body = await request.fold<BytesBuilder>(
        BytesBuilder(),
        (b, data) => b..add(data),
      );
      final response = request.response;
      try {
        expect(request.headers.value('Authorization'), 'Bearer local-test');
        switch (request.uri.path) {
          case '/upload/drive/v3/files':
            expect(request.method, 'POST');
            expect(request.uri.queryParameters['uploadType'], 'resumable');
            final metadata = jsonDecode(utf8.decode(body.takeBytes()));
            expect(metadata['parents'], ['appDataFolder']);
            expect(metadata['id'], 'same-id');
            starts++;
            response.headers.set('Location', session);
          case '/resume/audio':
            final range = request.headers.value('Content-Range')!;
            ranges.add(range);
            if (body.isEmpty) {
              response.statusCode = 308;
            } else if (stored.length == 0) {
              stored.add(body.takeBytes());
              response.statusCode = 308;
            } else if (retryTail) {
              retryTail = false;
              response.statusCode = 503;
            } else {
              stored.add(body.takeBytes());
            }
            if (response.statusCode == 308 && stored.length > 0) {
              response.headers.set('Range', 'bytes=0-${stored.length - 1}');
            }
          case '/drive/v3/files/same-id':
            checksums++;
            response.write(
              jsonEncode({
                'size': '${stored.length}',
                'md5Checksum': md5.convert(stored.toBytes()).toString(),
                'appProperties': {'card': 'card'},
              }),
            );
          default:
            response.statusCode = 404;
        }
      } finally {
        await response.close();
      }
    });
    await HttpOverrides.runZoned(
      () async {
        final drive = DriveApi(TestAccount(), network);
        String? checkpoint;
        final tags = {'type': 'audio', 'card': 'card'};
        Future<void> attempt() =>
            drive.upload('same-id', tags, file, checkpoint, (value) async {
              checkpoint = value;
            }, () => true);
        try {
          await expectLater(attempt(), throwsA(NetworkBlock.wifiRequired));
          expect(starts, 0);
          await network.setMobileData(true);
          await expectLater(
            attempt(),
            throwsA(isA<DriveFailure>().having((e) => e.status, 'status', 503)),
          );
          expect(checkpoint, session);
          await network.setMobileData(false);
          await expectLater(attempt(), throwsA(NetworkBlock.wifiRequired));
          expect(checkpoint, session);
          route = 'wifi';
          await attempt();
        } finally {
          drive.close();
        }
      },
      createHttpClient: (_) => LoopbackClient(
        LoopbackOverrides().createHttpClient(null),
        server.port,
      ),
    );
    final size = original.length;
    expect(starts, 1);
    expect(checksums, 1);
    expect(ranges, [
      'bytes */$size',
      'bytes 0-${chunk - 1}/$size',
      'bytes $chunk-${size - 1}/$size',
      'bytes */$size',
      'bytes $chunk-${size - 1}/$size',
    ]);
    expect(stored.length, size);
    expect(sha256.convert(stored.toBytes()), sha256.convert(original));
  });
}
