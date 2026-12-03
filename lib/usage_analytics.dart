import 'dart:async';
import 'dart:io';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n/l10n.dart';

class UsageAnalytics {
  static const _channel = MethodChannel(
    'io.github.simonchung.thoughts_aloud/analytics',
  );

  static void start() {
    // Local recording must remain available if Firebase initialization fails.
    unawaited(
      read().then<void>(
        (_) {},
        onError: (Object _) {
          debugPrint('Usage analytics unavailable.');
        },
      ),
    );
  }

  static Future<bool> read() async {
    final app = await Firebase.initializeApp();
    final enabled = app.isAutomaticDataCollectionEnabled;
    await FirebaseAnalytics.instance.setAnalyticsCollectionEnabled(enabled);
    return enabled;
  }

  static Future<void> setEnabled(bool enabled) async {
    final app = Firebase.app();
    if (enabled && Platform.isIOS) {
      await _channel.invokeMethod<void>('requestTracking');
    }
    await app.setAutomaticDataCollectionEnabled(enabled);
    await FirebaseAnalytics.instance.setAnalyticsCollectionEnabled(enabled);
  }
}

class UsageAnalyticsTile extends StatefulWidget {
  const UsageAnalyticsTile({super.key});

  @override
  State<UsageAnalyticsTile> createState() => _UsageAnalyticsTileState();
}

class _UsageAnalyticsTileState extends State<UsageAnalyticsTile> {
  bool? enabled;
  bool busy = true;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    _update();
  }

  Future<void> _update([bool? choice]) async {
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      if (choice == null) {
        enabled = await UsageAnalytics.read();
      } else {
        await UsageAnalytics.setEnabled(choice);
        enabled = choice;
      }
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    if (failed) {
      return ListTile(
        title: Text(s.usageAnalytics),
        subtitle: Text(s.usageAnalyticsError),
        trailing: const Icon(Icons.refresh),
        onTap: _update,
      );
    }
    return SwitchListTile(
      title: Text(s.usageAnalytics),
      subtitle: Text(s.usageAnalyticsDetail),
      value: enabled ?? false,
      onChanged: busy ? null : _update,
    );
  }
}
