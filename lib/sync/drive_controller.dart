import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../card_store.dart';
import '../network_policy.dart';
import 'card_revision.dart';
import 'drive_api.dart';
import 'drive_store.dart';
import 'drive_sync.dart';

enum DriveStatus {
  local,
  waiting,
  wifiRequired,
  working,
  current,
  reconnect,
  full,
  cleared,
  update,
  error,
}

class DrivePreview {
  DrivePreview(
    this.account,
    this.remote,
    this.store,
    this.local,
    this.cloudCount,
    this.originals,
    this.localOriginals,
  );
  final GoogleSignInAccount account;
  final DriveApi remote;
  final DriveStore store;
  final LibraryContents local;
  final int cloudCount;
  final Map<String, int> originals, localOriginals;
  String estimate(bool merge) {
    final all = {...originals, if (merge) ...localOriginals};
    final mb = all.values.fold(0, (a, b) => a + b) / 1048576;
    return '${all.length} · ${mb.toStringAsFixed(1)} MB';
  }
}

class DriveController extends ChangeNotifier with WidgetsBindingObserver {
  DriveController(this.local, this.network);
  final NetworkPolicy network;
  NetworkBlock? _lastBlock;
  final CardStore local;
  DriveStore? store;
  DriveApi? api;
  String? owner, email;
  bool audio = false;
  double? progress;
  DriveStatus status = DriveStatus.local;
  int pending = 0, pendingAudio = 0, revision = 0;
  List<Map<String, Object?>> recovered = [];
  late final Database config;
  late final Directory root;
  late final String device;
  Future<void>? _sdk, _running;
  FirebaseAuth? _auth;
  StreamSubscription<User?>? _authChanges;
  GoogleSignInAccount? _selected;

  UserInfo? get googleIdentity => _auth?.currentUser?.providerData
      .where((provider) => provider.providerId == 'google.com')
      .firstOrNull;

  Future<FirebaseAuth> _firebase() async {
    await Firebase.initializeApp();
    final auth = FirebaseAuth.instance;
    if (!_disposed && _auth == null) {
      _auth = auth;
      _authChanges = auth.authStateChanges().listen((_) => emit());
    }
    return auth;
  }

  Future<void> _restoreLogin() async {
    try {
      await _firebase();
    } on FirebaseException {
      // The Drive session can still restore independently.
    } on MissingPluginException {
      // Local-only hosts do not have Firebase plugins.
    }
  }

  Future<void> signIn() async {
    await network.check();
    await _initSdk();
    final account = await GoogleSignIn.instance.authenticate();
    if (owner != null && account.id != owner) throw const DriveFailure(401);
    await network.check();
    final token = account.authentication.idToken;
    if (token == null) throw FirebaseAuthException(code: 'missing-id-token');
    final auth = await _firebase();
    await auth.signInWithCredential(
      GoogleAuthProvider.credential(idToken: token),
    );
    _selected = account;
    emit();
  }

  Timer? _timer;
  bool _foreground = true, _disposed = false;
  int _generation = 0, _failures = 0;
  bool _again = false;
  Future<void> _initSdk() => _sdk ??= GoogleSignIn.instance.initialize(
    clientId: Platform.isIOS ? iosDriveClientId : null,
    serverClientId: Platform.isAndroid ? androidAudience : null,
  );
  void emit() {
    if (!_disposed) notifyListeners();
  }

  Future<void> start() async {
    root = Directory(p.join((await local.root).path, '.drive'));
    await root.create(recursive: true);
    config = await openDatabase(
      p.join(root.path, 'accounts.sqlite'),
      version: 1,
      onCreate: (db, _) async {
        await db.execute(
          'CREATE TABLE settings(id TEXT PRIMARY KEY NOT NULL, owner TEXT, email TEXT)',
        );
        await db.insert('settings', {'id': const Uuid().v4()});
      },
    );
    final settings = (await config.query('settings')).single;
    device = settings['id'] as String;
    owner = settings['owner'] as String?;
    email = settings['email'] as String?;
    unawaited(_restoreLogin());
    _lastBlock = network.blocked;
    network.addListener(_networkChanged);
    WidgetsBinding.instance.addObserver(this);
    if (owner != null) {
      store = await _open(owner!);
      audio = await store!.pref('uploadAudio') == '1';
      store!.onEdit = _edited;
      status = DriveStatus.waiting;
      await counts();
      schedule(Duration.zero);
    }
  }

  void _networkChanged() {
    final block = network.blocked;
    if (block == _lastBlock) return;
    _lastBlock = block;
    if (store == null ||
        !const {
          DriveStatus.waiting,
          DriveStatus.wifiRequired,
          DriveStatus.working,
          DriveStatus.current,
        }.contains(status)) {
      return;
    }
    if (block == null) {
      if (_running != null) _again = true;
      schedule(Duration.zero);
    } else {
      _timer?.cancel();
      status = describe(block);
      progress = null;
      emit();
    }
  }

  Future<DriveStore> _open(String id) => DriveStore.open(
    Directory(p.join(root.path, sha256.convert(utf8.encode(id)).toString())),
    device,
  );

  Future<DrivePreview> preview() async {
    await network.check();
    await _initSdk();
    await network.check();
    final expected = owner ?? googleIdentity?.uid;
    if (expected == null) throw const DriveFailure(401);
    // Reconnect interactively if Drive revoked its grant. A fresh login can
    // reuse the account just selected without a second account picker.
    final cached = _selected;
    final a = cached != null && cached.id == expected && owner == null
        ? cached
        : await GoogleSignIn.instance.authenticate();
    if (a.id != expected) throw const DriveFailure(401);
    final auth = a.authorizationClient;
    await network.check();
    if (await auth.authorizationForScopes([driveScope]) == null) {
      await network.check();
      await auth.authorizeScopes([driveScope]);
    }
    final remote = DriveApi(a, network);
    try {
      final target = await _open(a.id);
      // The normal pull also prunes deleted records. A preview only lists files.
      final live = <String>{}, deleted = <String>{};
      String? page;
      do {
        final list = await remote.files(page: page);
        for (final f in list.files) {
          final id = f.tags['card'];
          if (id == null || samples.contains(id)) continue;
          if (f.tags['type'] == 'delete') deleted.add(id);
          if (f.tags['type'] == 'op') live.add(id);
        }
        page = list.next;
      } while (page != null);
      final contents = await local.load();
      final sizes = <String, int>{};
      for (final c in contents.cards) {
        sizes[c.id] = await File(c.audioPath).length();
      }
      return DrivePreview(
        a,
        remote,
        target,
        contents,
        live.difference(deleted).length,
        await target.originalSizes(),
        sizes,
      );
    } catch (_) {
      remote.close();
      rethrow;
    }
  }

  Future<void> connect(
    DrivePreview next, {
    required bool merge,
    required bool upload,
  }) async {
    await _stop();
    final s = next.store;
    if (merge) await s.importLegacy(next.local);
    await s.setPref('uploadAudio', upload ? '1' : '0');
    await config.update(
      'settings',
      {'owner': next.account.id, 'email': next.account.email},
      where: 'id=?',
      whereArgs: [device],
    );
    owner = next.account.id;
    email = next.account.email;
    store = s;
    api = next.remote;
    audio = upload;
    s.onEdit = _edited;
    status = DriveStatus.waiting;
    revision++;
    await counts();
    emit();
    schedule(Duration.zero);
  }

  Future<void> _stop() async {
    _generation++;
    _timer?.cancel();
    store?.onEdit = null;
    api?.close();
    api = null;
    await _running;
  }

  Future<void> disconnect() async {
    final auth = _auth;
    if (auth != null && auth.currentUser != null) await auth.signOut();
    _selected = null;
    await _stop();
    await config.update(
      'settings',
      {'owner': null, 'email': null},
      where: 'id=?',
      whereArgs: [device],
    );
    owner = null;
    email = null;
    store = null;
    audio = false;
    pending = 0;
    pendingAudio = 0;
    status = DriveStatus.local;
    revision++;
    emit();
    try {
      await _initSdk();
      await GoogleSignIn.instance.signOut();
    } catch (_) {
      /* Local session is closed. */
    }
  }

  Future<void> setAudio(bool enabled) async {
    await store!.setPref('uploadAudio', enabled ? '1' : '0');
    audio = enabled;
    _edited();
  }

  Future<void> counts() async {
    final s = store;
    if (s == null) return;
    final operations =
        Sqflite.firstIntValue(
          await s.db.rawQuery(
            'SELECT count(*) FROM operations WHERE pending=1',
          ),
        ) ??
        0;
    final files = audio
        ? Sqflite.firstIntValue(
                await s.db.rawQuery(
                  'SELECT count(*) FROM media WHERE original=1 AND digest IS NULL',
                ),
              ) ??
              0
        : 0;
    final drafts = await s.db.query('recovered');
    if (store == s) {
      recovered = drafts;
      pending = operations;
      pendingAudio = files;
    }
  }

  void _edited() {
    if (status != DriveStatus.cleared && status != DriveStatus.update) {
      status = DriveStatus.waiting;
      if (_running != null) _again = true;
      schedule(const Duration(seconds: 1));
    }
    unawaited(counts().then((_) => emit()));
  }

  void schedule(Duration delay) {
    _timer?.cancel();
    if (!_disposed && _foreground && store != null) {
      _timer = Timer(delay, () => unawaited(sync()));
    }
  }

  DriveStatus describe(Object e) {
    if (e is IOException ||
        e is TimeoutException ||
        e is GoogleSignInException) {
      e = network.blocked ?? e;
    }
    if (e == NetworkBlock.wifiRequired) return DriveStatus.wifiRequired;
    if (e == NetworkBlock.offline) return DriveStatus.waiting;
    if (e is CloudCleared) return DriveStatus.cleared;
    if (e is SyncFormatException) return DriveStatus.update;
    if (e is DriveFailure) {
      if (e.status == 401 ||
          (e.status == 403 && e.reason == 'insufficientPermissions')) {
        return DriveStatus.reconnect;
      }
      if (e.reason == 'storageQuotaExceeded') return DriveStatus.full;
      if (e.status == 0 ||
          e.status == 429 ||
          e.status >= 500 ||
          e.reason.contains('RateLimit') ||
          e.reason == 'rateLimitExceeded') {
        return DriveStatus.waiting;
      }
    }
    if (e is SocketException || e is TimeoutException || e is HttpException) {
      return DriveStatus.waiting;
    }
    if (e is GoogleSignInException) return DriveStatus.reconnect;
    return DriveStatus.error;
  }

  Future<void> sync() {
    final running = _running;
    if (running != null) return running;
    if (store == null || _disposed) return Future.value();
    return _running = _sync(_generation).whenComplete(() {
      _running = null;
      if (_again) {
        _again = false;
        schedule(const Duration(seconds: 1));
      }
    });
  }

  Future<void> _sync(int generation) async {
    final s = store!;
    bool active() => generation == _generation && !_disposed;
    try {
      await network.check();
      if (!active()) return;
      status = DriveStatus.working;
      progress = null;
      emit();
      var remote = api;
      if (remote == null) {
        await _initSdk();
        await network.check();
        if (!active()) return;
        final account = await GoogleSignIn.instance
            .attemptLightweightAuthentication();
        if (!active()) return;
        if (account == null || account.id != owner) {
          throw const DriveFailure(401);
        }
        remote = DriveApi(account, network);
        api = remote;
      }
      remote.onProgress = (sent, size) {
        if (active()) {
          progress = sent / size;
          emit();
        }
      };
      await DriveSync(s, remote, active: active, sendAudio: () => audio).run();
      if (!active()) return;
      await s.load();
      if (!active()) return;
      status = s.histories.values.any((h) => h.incomplete)
          ? DriveStatus.waiting
          : DriveStatus.current;
      _failures = 0;
    } catch (e) {
      if (!active()) return;
      status = describe(e);
      _failures = (_failures + 1).clamp(0, 5);
    }
    if (!active()) return;
    await counts();
    progress = null;
    if (status == DriveStatus.current && (pending > 0 || pendingAudio > 0)) {
      status = DriveStatus.waiting;
    }
    revision++;
    emit();
    if (status == DriveStatus.current || status == DriveStatus.waiting) {
      schedule(
        Duration(
          seconds: status == DriveStatus.current ? 30 : 5 * (1 << _failures),
        ),
      );
    }
  }

  Future<void> resetCloud() async {
    final s = store, remote = api;
    if (s == null || remote == null || status != DriveStatus.cleared) return;
    await network.check();
    await DriveSync(
      s,
      remote,
      active: () => store == s,
      sendAudio: () => audio,
    ).resetAfterWipe();
    await sync();
  }

  Future<String> play(String card) async {
    final s = store!;
    final local = s.cachedAudio[card];
    if (local != null && await File(local).exists()) return local;
    await network.check();
    final remote = api;
    if (remote == null) throw const DriveFailure(401);
    return s.fetchAudio(card, remote);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      schedule(Duration.zero);
    } else {
      _timer?.cancel();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_authChanges?.cancel());
    _generation++;
    _timer?.cancel();
    api?.close();
    network.removeListener(_networkChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
