import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoughts_aloud/card_store.dart';
import 'package:thoughts_aloud/l10n/l10n.dart';
import 'package:thoughts_aloud/network_policy.dart';
import 'package:thoughts_aloud/sync/drive_controller.dart';
import 'package:thoughts_aloud/sync/drive_settings_page.dart';
import 'package:thoughts_aloud/sync/drive_store.dart';

class _Network extends Fake implements NetworkPolicy {}

class _Store extends Fake implements DriveStore {}

class _GoogleUser extends Fake implements UserInfo {
  @override
  String get uid => 'google-account';
  @override
  String get email => 'tester@example.org';
}

class _Controller extends DriveController {
  _Controller() : super(CardStore(), _Network());
  @override
  UserInfo? googleIdentity;
  bool rejectLogin = false;
  int syncCalls = 0;

  @override
  Future<void> signIn() async {
    if (rejectLogin) {
      throw FirebaseAuthException(code: 'network-request-failed');
    }
    googleIdentity = _GoogleUser();
    emit();
  }

  @override
  Future<void> disconnect() async {
    googleIdentity = null;
    emit();
  }

  @override
  Future<void> sync() async => syncCalls++;
}

Future<void> showSettings(WidgetTester tester, DriveController drive) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: DriveSettingsPage(drive: drive),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Google login and logout work without enabling Drive', (
    tester,
  ) async {
    final drive = _Controller();
    await showSettings(tester, drive);
    expect(find.text('Enable Drive sync'), findsNothing);
    await tester.tap(find.text('Sign in with Google'));
    await tester.pumpAndSettle();
    expect(find.text('tester@example.org'), findsOneWidget);
    expect(find.text('Enable Drive sync'), findsOneWidget);
    expect(drive.store, isNull);
    expect(drive.syncCalls, 0);
    await tester.tap(find.text('Sign out of Google'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in with Google'), findsOneWidget);
    expect(find.text('tester@example.org'), findsNothing);
  });

  testWidgets('A legacy Drive session can sync after Firebase login fails', (
    tester,
  ) async {
    final drive = _Controller()
      ..owner = 'google-account'
      ..email = 'tester@example.org'
      ..store = _Store()
      ..status = DriveStatus.current
      ..rejectLogin = true;
    await showSettings(tester, drive);
    await tester.tap(find.text('Sign in with Google'));
    await tester.pumpAndSettle();
    final s = AppLocalizations.of(
      tester.element(find.byType(DriveSettingsPage)),
    );
    expect(find.text(s.googleLoginError), findsOneWidget);
    await tester.ensureVisible(find.text(s.driveSyncNow));
    await tester.tap(find.text(s.driveSyncNow));
    await tester.pumpAndSettle();
    expect(drive.syncCalls, 1);
    expect(drive.owner, 'google-account');
  });
}
