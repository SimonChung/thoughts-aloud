import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../network_policy.dart';
import 'card_revision.dart';

const driveScope = 'https://www.googleapis.com/auth/drive.appdata';
// Drive grants belong to the original OAuth project on both platforms.
const iosDriveClientId =
    '953237221809-ofmhfjbkgmcoctfivnu08e5qt2ks8i0t.apps.googleusercontent.com';
const androidAudience =
    '953237221809-fvjl4i7s3tkus33j1s4ubfc3796fa09j.apps.googleusercontent.com';

class DriveFailure implements Exception {
  const DriveFailure(this.status, [this.reason = '']);
  final int status;
  final String reason;
}

class RemoteFile {
  RemoteFile(this.id, this.tags);
  factory RemoteFile.fromJson(Json data) => RemoteFile(
    data['id'] as String,
    Map<String, String>.from(data['appProperties'] ?? {}),
  );
  final String id;
  final Map<String, String> tags;
}

typedef DrivePage = ({List<RemoteFile> files, String? next, String? cursor});

abstract interface class CardCloud {
  Future<String> allocate();
  Future<String> cursor();
  Future<DrivePage> files({String? page, String? card});
  Future<DrivePage> changes(String page);
  Future<String> read(String id);
  Future<RemoteFile?> info(String id);
  Future<void> put(String id, Map<String, String> tags, String value);
  Future<void> upload(
    String id,
    Map<String, String> tags,
    File source,
    String? session,
    Future<void> Function(String?) checkpoint,
    bool Function() allowed,
  );
  Future<void> download(String id, File destination);
  Future<void> remove(String id);
}

class DriveApi implements CardCloud {
  DriveApi(this.account, this.network);
  final NetworkPolicy network;
  final GoogleSignInAccount account;
  void Function(int, int)? onProgress;
  late final _http = CloudHttpClient(network, const Duration(seconds: 20));
  void close() => _http.close();

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.https('www.googleapis.com', path, query);

  Future<HttpClientResponse> _send(
    String method,
    Uri uri, {
    List<int>? body,
    String? type,
    Map<String, String> headers = const {},
  }) async {
    final auth = account.authorizationClient;
    for (var attempt = 0; ; attempt++) {
      await network.check();
      final token = await auth.authorizationForScopes([driveScope]);
      if (token == null) throw const DriveFailure(401);
      final req = await _http.openUrl(method, uri);
      req.followRedirects = false;
      req.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${token.accessToken}',
      );
      for (final entry in headers.entries) {
        req.headers.set(entry.key, entry.value);
      }
      if (type != null) req.headers.set('Content-Type', type);
      if (body != null) {
        req.contentLength = body.length;
        req.add(body);
      }
      final res = await req.close().timeout(const Duration(seconds: 60));
      if (res.statusCode != 401 || attempt != 0) return res;
      await res.drain<void>();
      await auth.clearAuthorizationToken(accessToken: token.accessToken);
    }
  }

  Future<String> _body(HttpClientResponse res) async {
    final text = await utf8.decoder
        .bind(res)
        .join()
        .timeout(const Duration(seconds: 60));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      String reason = '';
      try {
        reason =
            (jsonDecode(text)['error']['errors'] as List).first['reason']
                as String;
      } catch (_) {}
      throw DriveFailure(res.statusCode, reason);
    }
    return text;
  }

  Future<Json> _get(Uri uri) async =>
      jsonDecode(await _body(await _send('GET', uri))) as Json;
  @override
  Future<String> allocate() async =>
      (await _get(
            _uri('/drive/v3/files/generateIds', {
              'count': '1',
              'space': 'appDataFolder',
            }),
          ))['ids'][0]
          as String;
  @override
  Future<String> cursor() async =>
      (await _get(_uri('/drive/v3/changes/startPageToken')))['startPageToken']
          as String;
  @override
  Future<DrivePage> files({String? page, String? card}) async {
    if (card != null && !isCardId(card)) throw const FormatException();
    final query = card == null
        ? 'trashed = false'
        : "trashed = false and appProperties has { key='card' and value='$card' }";
    final value = await _get(
      _uri('/drive/v3/files', {
        'spaces': 'appDataFolder',
        'pageSize': '1000',
        'fields': 'nextPageToken,files(id,appProperties)',
        'q': query,
        'pageToken': ?page,
      }),
    );
    return (
      files: [for (final f in value['files']) RemoteFile.fromJson(f as Json)],
      next: value['nextPageToken'] as String?,
      cursor: null,
    );
  }

  @override
  Future<DrivePage> changes(String page) async {
    final value = await _get(
      _uri('/drive/v3/changes', {
        'spaces': 'appDataFolder',
        'pageToken': page,
        'pageSize': '1000',
        'fields': 'nextPageToken,newStartPageToken,changes(removed,file(id,trashed,appProperties))',
      }),
    );
    return (
      files: [
        for (final c in value['changes'])
          if (c['removed'] != true &&
              c['file'] != null &&
              c['file']['trashed'] != true)
            RemoteFile.fromJson(c['file'] as Json),
      ],
      next: value['nextPageToken'] as String?,
      cursor: value['newStartPageToken'] as String?,
    );
  }

  Uri _file(String id, [Map<String, String>? query]) {
    if (!isDriveId(id)) throw const FormatException('Invalid Drive ID');
    return _uri('/drive/v3/files/$id', query);
  }

  @override
  Future<String> read(String id) async =>
      _body(await _send('GET', _file(id, {'alt': 'media'})));
  @override
  Future<RemoteFile?> info(String id) async {
    try {
      return RemoteFile.fromJson(
        await _get(_file(id, {'fields': 'id,appProperties'})),
      );
    } on DriveFailure catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  Json _metadata(String id, Map<String, String> tags) => {
    'id': id,
    'name': tags['event'] ?? id,
    'parents': ['appDataFolder'],
    'appProperties': tags,
  };
  @override
  Future<void> put(String id, Map<String, String> tags, String value) async {
    final boundary = 'thoughtaloud_$id';
    final body =
        '--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${jsonEncode(_metadata(id, tags))}\r\n--$boundary\r\nContent-Type: application/json\r\n\r\n$value\r\n--$boundary--\r\n';
    final res = await _send(
      'POST',
      _uri('/upload/drive/v3/files', {'uploadType': 'multipart'}),
      type: 'multipart/related; boundary=$boundary',
      body: utf8.encode(body),
    );
    if (res.statusCode == 409) {
      await res.drain<void>();
      if (await read(id) == value) return;
      throw const DriveFailure(409);
    }
    await _body(res);
  }

  @override
  Future<void> remove(String id) async {
    final res = await _send('DELETE', _file(id));
    if (res.statusCode == 404) {
      await res.drain<void>();
      return;
    }
    await _body(res);
  }

  @override
  Future<void> upload(
    String id,
    Map<String, String> tags,
    File source,
    String? session,
    Future<void> Function(String?) checkpoint,
    bool Function() allowed,
  ) async {
    final size = await source.length();
    final checksum = (await md5.bind(source.openRead()).first).toString();
    Future<void> verify() async {
      final meta = await _get(
        _file(id, {'fields': 'size,md5Checksum,appProperties'}),
      );
      if (meta['size'] != '$size' ||
          meta['md5Checksum'] != checksum ||
          meta['appProperties']?['card'] != tags['card']) {
        throw const FormatException('Drive audio checksum mismatch');
      }
    }

    if (!allowed()) throw const DriveFailure(0, 'paused');
    if (session == null) {
      final res = await _send(
        'POST',
        _uri('/upload/drive/v3/files', {'uploadType': 'resumable'}),
        type: 'application/json',
        body: utf8.encode(jsonEncode(_metadata(id, tags))),
        headers: {
          'X-Upload-Content-Type': 'application/octet-stream',
          'X-Upload-Content-Length': '$size',
        },
      );
      if (res.statusCode == 409) {
        await res.drain<void>();
        await verify();
        return;
      }
      session = res.headers.value('location');
      await _body(res);
      if (session == null) {
        throw const FormatException('Missing upload location');
      }
      await checkpoint(session);
    }
    final url = Uri.parse(session);
    if (url.scheme != 'https' ||
        url.userInfo.isNotEmpty ||
        url.port != 443 ||
        !(url.host == 'googleapis.com' ||
            url.host.endsWith('.googleapis.com'))) {
      throw const FormatException('Invalid upload location');
    }
    Future<int> offset(HttpClientResponse res) async {
      if (res.statusCode == 308) {
        final range = res.headers.value('range');
        await res.drain<void>();
        return range == null ? 0 : int.parse(range.split('-').last) + 1;
      }
      if (res.statusCode == 404 || res.statusCode == 410) {
        await checkpoint(null);
        await res.drain<void>();
        if (await info(id) != null) {
          await verify();
          return size;
        }
        throw const DriveFailure(503, 'resumeExpired');
      }
      await _body(res);
      await verify();
      return size;
    }

    var start = await offset(
      await _send(
        'PUT',
        url,
        body: const [],
        headers: {'Content-Range': 'bytes */$size'},
      ),
    );
    final f = await source.open();
    try {
      while (start < size) {
        if (!allowed()) throw const DriveFailure(0, 'paused');
        await f.setPosition(start);
        final bytes = await f.read(math.min(1024 * 1024, size - start));
        if (bytes.isEmpty) {
          throw const FormatException('Source recording truncated');
        }
        final end = start + bytes.length;
        final next = await offset(
          await _send(
            'PUT',
            url,
            type: 'application/octet-stream',
            body: bytes,
            headers: {'Content-Range': 'bytes $start-${end - 1}/$size'},
          ),
        );
        if (next <= start || next > size) {
          throw const FormatException('Invalid upload offset');
        }
        start = next;
        onProgress?.call(start, size);
      }
    } finally {
      await f.close();
    }
  }

  @override
  Future<void> download(String id, File destination) async {
    final res = await _send('GET', _file(id, {'alt': 'media'}));
    if (res.statusCode != 200) {
      await _body(res);
      throw const DriveFailure(502);
    }
    await res
        .timeout(const Duration(seconds: 60))
        .pipe(destination.openWrite());
  }
}
