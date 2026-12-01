import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const networkChannel = MethodChannel(
  'io.github.simonchung.thoughts_aloud/network',
);

enum NetworkBlock implements Exception { offline, wifiRequired }

class NetworkPolicy extends ChangeNotifier {
  NetworkPolicy() {
    networkChannel.setMethodCallHandler((call) async {
      if (call.method == 'routeChanged') _setRoute(call.arguments as String);
    });
    initialized = _load();
  }

  late final Future<void> initialized;
  String _route = 'offline';
  bool allowMobileData = false, saving = false, loaded = false;
  bool _disposed = false;

  NetworkBlock? get blocked => switch (_route) {
    'wifi' || 'ethernet' => null,
    'cellular' || 'other' => allowMobileData ? null : NetworkBlock.wifiRequired,
    _ => NetworkBlock.offline,
  };

  Future<void> _load() async {
    try {
      allowMobileData =
          await networkChannel.invokeMethod<bool>('readMobileData') ?? false;
    } on PlatformException {
      allowMobileData = false;
    } on MissingPluginException {
      allowMobileData = false;
    }
    await _refreshRoute();
    loaded = true;
    _notify();
  }

  Future<void> setMobileData(bool value) async {
    if (saving || !loaded || allowMobileData == value) return;
    saving = true;
    _notify();
    try {
      await networkChannel.invokeMethod<void>('setMobileData', value);
      allowMobileData = value;
    } finally {
      saving = false;
      _notify();
    }
  }

  Future<void> check() async {
    await initialized;
    await _refreshRoute();
    if (blocked case final reason?) throw reason;
  }

  Future<void> _refreshRoute() async {
    try {
      _setRoute(
        await networkChannel.invokeMethod<String>('route') ?? 'offline',
      );
    } on PlatformException {
      _setRoute('offline');
    } on MissingPluginException {
      _setRoute('offline');
    }
  }

  void _setRoute(String route) {
    if (_route == route) return;
    _route = route;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    networkChannel.setMethodCallHandler(null);
    super.dispose();
  }
}

/// Drops live connections (including streamed audio) when the route becomes
/// restricted. A later permitted request opens a new connection pool.
class CloudHttpClient {
  CloudHttpClient(this.network, this.timeout) {
    network.addListener(_routeChanged);
  }
  final NetworkPolicy network;
  final Duration timeout;
  HttpClient? _client;
  bool _closed = false;

  Future<HttpClientRequest> openUrl(String method, Uri uri) async {
    await network.check();
    if (_closed) throw const HttpException('Client closed');
    final client = _client ??= HttpClient()..connectionTimeout = timeout;
    return client.openUrl(method, uri);
  }

  void _routeChanged() {
    if (network.blocked != null) {
      _client?.close(force: true);
      _client = null;
    }
  }

  void close() {
    _closed = true;
    network.removeListener(_routeChanged);
    _client?.close(force: true);
    _client = null;
  }
}
