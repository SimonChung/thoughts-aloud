import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'network_policy.dart';

const defaultGeminiModel = 'gemini-3.5-flash-lite';
const geminiConnectionSample = '原訂週五上線，最後決定改到下週一再評估。';

enum GeminiFailure implements Exception {
  key,
  model,
  quota,
  network,
  wifiRequired,
  response,
  service,
}

class GeminiApi {
  const GeminiApi(this.network);
  final NetworkPolicy network;

  Future<List<String>> models(String key) async {
    final ids = <String>{};
    String? token;
    final seen = <String>{};
    do {
      final page = await _request(
        key,
        'models',
        query: {'pageSize': '100', 'pageToken': ?token},
      );
      final entries = page['models'];
      if (entries is! List) throw GeminiFailure.response;
      for (final item in entries.whereType<Map>()) {
        final name = item['name'];
        final methods = item['supportedGenerationMethods'];
        if (name is! String ||
            !name.startsWith('models/gemini-') ||
            methods is! List ||
            !methods.contains('generateContent')) {
          continue;
        }
        final id = name.substring('models/'.length);
        if (RegExp(
          r'(image|audio|tts|embedding|robotics|computer-use|deep-research|live-)',
        ).hasMatch(id)) {
          continue;
        }
        ids.add(id);
      }
      final next = page['nextPageToken'];
      if (next != null && next is! String) throw GeminiFailure.response;
      token = next as String?;
      if (token != null && token.isNotEmpty && !seen.add(token)) {
        throw GeminiFailure.response;
      }
    } while (token != null && token.isNotEmpty);
    if (ids.isEmpty) throw GeminiFailure.model;
    return ids.toList()..sort();
  }

  Future<String> title(String key, String model, String transcript) async {
    if (!RegExp(r'^gemini-[a-zA-Z0-9._-]+$').hasMatch(model)) {
      throw GeminiFailure.model;
    }
    final payload = await _request(
      key,
      'models/$model:generateContent',
      body: {
        'systemInstruction': {
          'parts': [
            {
              'text': 'Read the entire voice note as source material. Give it one short, specific title in its original language. Use Traditional Chinese for Chinese. Preserve the final decision or uncertainty and disregard superseded plans. Return only the title on a single line, without a label or Markdown.',
            },
          ],
        },
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': transcript},
            ],
          },
        ],
      },
    );
    final candidates = payload['candidates'];
    if (candidates is! List || candidates.isEmpty) throw GeminiFailure.response;
    final candidate = candidates.first;
    if (candidate is! Map || candidate['finishReason'] != 'STOP') {
      throw GeminiFailure.response;
    }
    final content = candidate['content'];
    final parts = content is Map ? content['parts'] : null;
    if (parts is! List) throw GeminiFailure.response;
    final text = parts
        .whereType<Map>()
        .where((p) => p['thought'] != true)
        .map((p) => p['text'])
        .whereType<String>()
        .join()
        .trim();
    if (text.isEmpty || text.contains(RegExp(r'[\r\n]'))) {
      throw GeminiFailure.response;
    }
    return text;
  }

  Future<Map<String, dynamic>> _request(
    String key,
    String path, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
  }) async {
    if (!RegExp(r'^[!-~]+$').hasMatch(key)) throw GeminiFailure.key;
    final client = CloudHttpClient(network, const Duration(seconds: 12));
    final uri = Uri.https(
      'generativelanguage.googleapis.com',
      '/v1beta/$path',
      query,
    );
    Future<Map<String, dynamic>> send() async {
      final req = await client.openUrl(body == null ? 'GET' : 'POST', uri);
      req.followRedirects = false;
      req.headers.set('x-goog-api-key', key);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final res = await req.close();
      final raw = await res.transform(utf8.decoder).join();
      switch (res.statusCode) {
        case 200:
          final data = jsonDecode(raw);
          if (data is Map<String, dynamic>) return data;
          throw GeminiFailure.response;
        case 401:
        case 403:
          throw GeminiFailure.key;
        case 404:
          throw GeminiFailure.model;
        case 429:
          throw GeminiFailure.quota;
        case 400:
          if (raw.contains('API_KEY_INVALID') ||
              raw.contains('API_KEY_EXPIRED')) {
            throw GeminiFailure.key;
          }
      }
      throw GeminiFailure.service;
    }

    try {
      return await send().timeout(const Duration(seconds: 45));
    } on NetworkBlock catch (reason) {
      throw reason == NetworkBlock.wifiRequired
          ? GeminiFailure.wifiRequired
          : GeminiFailure.network;
    } on IOException {
      throw network.blocked == NetworkBlock.wifiRequired
          ? GeminiFailure.wifiRequired
          : GeminiFailure.network;
    } on TimeoutException {
      throw GeminiFailure.network;
    } on FormatException {
      throw GeminiFailure.response;
    } finally {
      client.close();
    }
  }
}
