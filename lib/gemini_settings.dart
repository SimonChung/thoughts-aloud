import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'gemini_api.dart';
import 'l10n/l10n.dart';

const geminiStorage = MethodChannel(
  'io.github.simonchung.thoughts_aloud/gemini-settings',
);

class GeminiSettings {
  const GeminiSettings({
    this.key = '',
    this.model = defaultGeminiModel,
    this.enabled = false,
  });
  final String key, model;
  final bool enabled;
  bool get canSuggest => enabled && key.isNotEmpty;
}

class GeminiController extends ChangeNotifier {
  GeminiController(this.api);
  final GeminiApi api;
  var settings = const GeminiSettings();
  bool ready = false;
  bool storageFailed = false;
  bool _disposed = false;

  Future<void> load() async {
    try {
      final raw = await geminiStorage.invokeMethod<String>('read');
      if (raw != null) {
        final map = jsonDecode(raw) as Map;
        settings = GeminiSettings(
          key: map['key'] as String,
          model: map['model'] as String,
          enabled: map['enabled'] as bool,
        );
      } else {
        settings = const GeminiSettings();
      }
      storageFailed = false;
    } catch (_) {
      storageFailed = true;
    } finally {
      ready = true;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> save(GeminiSettings value) async {
    await geminiStorage.invokeMethod<void>(
      'write',
      jsonEncode({
        'key': value.key,
        'model': value.model,
        'enabled': value.enabled,
      }),
    );
    settings = value;
    storageFailed = false;
    if (!_disposed) notifyListeners();
  }

  Future<void> remove() async {
    await geminiStorage.invokeMethod<void>('remove');
    settings = const GeminiSettings();
    storageFailed = false;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class GeminiScope extends InheritedNotifier<GeminiController> {
  const GeminiScope({
    required GeminiController controller,
    required super.child,
    super.key,
  }) : super(notifier: controller);
  static GeminiController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GeminiScope>()!.notifier!;
}

String geminiErrorMessage(BuildContext context, GeminiFailure error) =>
    switch (error) {
      GeminiFailure.key => context.l10n.geminiKeyError,
      GeminiFailure.model => context.l10n.geminiModelError,
      GeminiFailure.quota => context.l10n.geminiQuotaError,
      GeminiFailure.wifiRequired => context.l10n.wifiRequired,
      GeminiFailure.network => context.l10n.geminiNetworkError,
      GeminiFailure.response => context.l10n.titleFailed,
      GeminiFailure.service => context.l10n.geminiServiceError,
    };
