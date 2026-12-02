import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../card_store.dart';
import '../cards.dart';
import '../transcript_timing.dart';
import '../voice_media.dart';
import 'card_revision.dart';
import 'drive_api.dart';

class DriveStore extends CardStore {
  DriveStore._(this.directory, this.db, this.device);
  final Directory directory;
  final Database db;
  final String device;
  void Function()? onEdit;
  Map<String, CardHistory> histories = {};
  final cachedAudio = <String, String>{};

  static Future<DriveStore> open(
    Directory dir,
    String device, {
    DatabaseFactory? factory,
  }) async {
    await dir.create(recursive: true);
    final db = await (factory ?? databaseFactory).openDatabase(
      p.join(dir.path, 'cards.sqlite'),
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) async {
          await db.execute(
            'CREATE TABLE operations(id TEXT PRIMARY KEY NOT NULL, card TEXT NOT NULL, kind TEXT NOT NULL, body TEXT NOT NULL, remote TEXT UNIQUE, pending INTEGER NOT NULL)',
          );
          await db.execute('CREATE INDEX operations_card ON operations(card)');
          await db.execute(
            'CREATE TABLE recovered(id TEXT PRIMARY KEY NOT NULL, source TEXT NOT NULL UNIQUE, title TEXT NOT NULL, transcript TEXT NOT NULL)',
          );
          await db.execute(
            'CREATE TABLE media(id TEXT PRIMARY KEY NOT NULL, ext TEXT NOT NULL, original INTEGER NOT NULL, remote TEXT, session TEXT, digest TEXT)',
          );
          await db.execute(
            'CREATE TABLE preferences(id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL UNIQUE, value TEXT NOT NULL)',
          );
        },
      ),
    );
    return DriveStore._(dir, db, device);
  }

  Future<String?> pref(String key) async =>
      (await db.query(
            'preferences',
            where: 'name=?',
            whereArgs: [key],
          )).firstOrNull?['value']
          as String?;
  Future<void> setPref(
    String key,
    String value, {
    DatabaseExecutor? transaction,
  }) async {
    Future<void> write(DatabaseExecutor tx) async {
      if (await tx.update(
            'preferences',
            {'value': value},
            where: 'name=?',
            whereArgs: [key],
          ) ==
          0) {
        await tx.insert('preferences', {
          'id': const Uuid().v4(),
          'name': key,
          'value': value,
        });
      }
    }

    if (transaction != null) {
      await write(transaction);
    } else {
      await db.transaction(write);
    }
  }

  File audioFile(String id, String ext) {
    if (!isCardId(id) || !const {'wav', 'caf'}.contains(ext)) {
      throw const FormatException();
    }
    return File(p.join(directory.path, 'media', '$id.$ext'));
  }

  Future<CardHistory> _history(DatabaseExecutor tx, String id) async =>
      CardHistory(
        (await tx.query(
          'operations',
          columns: ['body'],
          where: 'card=?',
          whereArgs: [id],
        )).map((r) => CardRevision.parse(r['body'] as String)),
      );

  Future<CardHistory> cardHistory(String id) => _history(db, id);
  Future<Map<String, int>> originalSizes() async {
    final sizes = <String, int>{};
    for (final row in await db.query(
      'media',
      where: 'original=1 AND digest IS NULL',
    )) {
      final id = row['id'] as String;
      final file = audioFile(id, row['ext'] as String);
      if (await file.exists()) sizes[id] = await file.length();
    }
    return sizes;
  }

  Future<bool> hasPublishedDeletion(String id) async => (await db.query(
    'operations',
    where: 'card=? AND pending=0',
    whereArgs: [id],
  )).any((r) => CardRevision.parse(r['body'] as String).deleted);

  Future<void> _insert(
    DatabaseExecutor tx,
    CardRevision op, {
    String? remote,
    bool pending = true,
  }) async {
    final body = jsonEncode(op.toJson());
    final prior = (await tx.query(
      'operations',
      where: 'id=?',
      whereArgs: [op.id],
    )).firstOrNull;
    if (prior != null) {
      if (prior['body'] != body || prior['card'] != op.card) {
        throw const FormatException('Revision collision');
      }
      if (remote != null) {
        await tx.update(
          'operations',
          {'remote': remote, 'pending': 0},
          where: 'id=?',
          whereArgs: [op.id],
        );
      }
      return;
    }
    await tx.insert('operations', {
      'id': op.id,
      'card': op.card,
      'kind': op.deleted
          ? 'delete'
          : op.values.containsKey('audio')
          ? 'audio'
          : 'edit',
      'body': body,
      'remote': remote,
      'pending': pending ? 1 : 0,
    });
  }

  Future<void> applyRemote(CardRevision op, String fileId) =>
      db.transaction((tx) async {
        final h = await _history(tx, op.card);
        if (!op.deleted && h.deleted) return;
        if (op.deleted && !h.deleted) {
          final unsent = await tx.query(
            'operations',
            where: "card=? AND pending=1 AND kind='edit'",
            whereArgs: [op.card],
          );
          final hasText = unsent.any((r) {
            final v = CardRevision.parse(r['body'] as String).values;
            return v.containsKey('title') || v.containsKey('transcript');
          });
          if (hasText) {
            final pendingIds = unsent.map((r) => r['id']).toSet();
            String localText(String field) {
              final localValues = h.heads[field]?.entries
                  .where((e) => pendingIds.contains(e.key))
                  .map((e) => e.value as String)
                  .toSet();
              return localValues != null && localValues.isNotEmpty
                  ? localValues.join('\n\n')
                  : h.value(field) as String? ?? '';
            }

            await tx.insert('recovered', {
              'id': const Uuid().v4(),
              'source': op.card,
              'title': localText('title'),
              'transcript': localText('transcript'),
            }, conflictAlgorithm: ConflictAlgorithm.ignore);
          }
        }
        await _insert(tx, op, remote: fileId, pending: false);
      });

  Future<void> recover(String id, {required bool keep}) async {
    await db.transaction((tx) async {
      final r = (await tx.query(
        'recovered',
        where: 'id=?',
        whereArgs: [id],
      )).single;
      if (keep) {
        await _change(tx, id, {
          'record': {
            'createdAt': DateTime.now().toUtc().toIso8601String(),
            'seconds': 0,
            'origin': device,
          },
          'title': r['title'],
          'transcript': r['transcript'],
        });
      }
      await tx.delete('recovered', where: 'id=?', whereArgs: [id]);
    });
    onEdit?.call();
  }

  Future<void> _change(
    DatabaseExecutor tx,
    String id,
    Json values, {
    FieldVersions? base,
  }) async {
    final h = await _history(tx, id);
    if (h.deleted) throw StateError('Card has been deleted');
    await _insert(
      tx,
      CardRevision.local(id, device, values, base ?? h.versions),
    );
  }

  @override
  FieldVersions? editVersions(String id) => histories[id]?.versions;
  @override
  Future<void> edit(
    VoiceCard card,
    CardTextChanges changes, {
    FieldVersions? base,
  }) async {
    await db.transaction(
      (tx) => _change(tx, card.id, {
        if (changes.title != null) 'title': changes.title,
        if (changes.transcript != null) 'transcript': changes.transcript,
      }, base: base),
    );
    onEdit?.call();
  }

  @override
  Future<void> bookmark(String id, bool saved) async {
    await db.transaction((tx) => _change(tx, id, {'saved': saved}));
    onEdit?.call();
  }

  @override
  Future<void> setArchived(String id, bool archived) async {
    await db.transaction((tx) => _change(tx, id, {'archived': archived}));
    onEdit?.call();
  }

  @override
  Future<void> delete(VoiceCard card) async {
    await db.transaction((tx) => _change(tx, card.id, {'deleted': true}));
    await cleanLocal(card.id);
    onEdit?.call();
  }

  Future<void> cleanLocal(String id) async {
    // A crash after the tombstone is durable can resume this cleanup on load.
    final mediaDir = audioFile(id, 'wav').parent;
    if (await mediaDir.exists()) {
      await for (final file in mediaDir.list(followLinks: false)) {
        if (file is File && p.basename(file.path).startsWith('$id.')) {
          await file.delete();
        }
      }
    }
    await db.delete('media', where: 'id=?', whereArgs: [id]);
    cachedAudio.remove(id);
  }

  Future<void> _copy(File source, File destination) async {
    await destination.parent.create(recursive: true);
    if (await destination.exists()) {
      if (await source.length() != await destination.length() ||
          (await sha256.bind(source.openRead()).first).toString() !=
              (await sha256.bind(destination.openRead()).first).toString()) {
        throw const FormatException('Conflicting local recordings');
      }
      return;
    }
    if (await source.length() == 0) {
      throw const FormatException('Empty recording');
    }
    final staging = File('${destination.path}.${const Uuid().v4()}.part');
    try {
      await source.copy(staging.path);
      await staging.rename(destination.path);
    } finally {
      if (await staging.exists()) await staging.delete();
    }
  }

  @override
  Future<RecordedCard> save(
    VoiceDraft draft,
    CardText content,
    DateTime date,
    int seconds,
  ) async {
    final ext = p.extension(draft.path).substring(1);
    final audio = audioFile(draft.id, ext);
    await _copy(File(draft.path), audio);
    await db.transaction((tx) async {
      await _change(tx, draft.id, {
        'record': {
          'createdAt': date.toUtc().toIso8601String(),
          'seconds': seconds,
          if (draft.cues.isNotEmpty)
            'cues': draft.cues.map((c) => c.toJson()).toList(),
          'origin': device,
        },
        'title': content.title,
        'transcript': content.transcript,
      });
      await tx.insert('media', {'id': draft.id, 'ext': ext, 'original': 1});
    });
    try {
      await File(draft.path).parent.delete(recursive: true);
    } on FileSystemException {
      /* draft cleanup */
    }
    onEdit?.call();
    return RecordedCard(
      draft.id,
      content,
      date,
      seconds,
      audio.path,
      draft.cues,
    );
  }

  Future<void> importLegacy(LibraryContents contents) async {
    if (await pref('imported') == '1') return;
    final prepared = <String, String>{};
    for (final card in contents.cards) {
      final ext = p.extension(card.audioPath).substring(1);
      if ((await _history(db, card.id)).deleted) continue;
      await _copy(File(card.audioPath), audioFile(card.id, ext));
      prepared[card.id] = ext;
    }
    await db.transaction((tx) async {
      if ((await tx.query(
        'preferences',
        where: "name='imported'",
      )).isNotEmpty) {
        return;
      }
      Future<void> import(String id, Json values) async {
        final state = await _history(tx, id);
        if (state.deleted) return;
        final diff = Map<String, dynamic>.from(values)
          ..removeWhere(
            (key, value) => jsonEncode(state.value(key)) == jsonEncode(value),
          );
        // Independent snapshots are concurrent, even if the same UUID was imported elsewhere.
        if (diff.isNotEmpty) await _change(tx, id, diff, base: {});
      }

      for (final c in contents.cards) {
        final ext = prepared[c.id];
        if (ext == null) continue;
        await import(c.id, {
          'record': {
            'createdAt': c.createdAt.toUtc().toIso8601String(),
            'seconds': c.seconds,
            if (c.cues.isNotEmpty)
              'cues': c.cues.map((v) => v.toJson()).toList(),
            'origin': null,
          },
          'title': c.content.title,
          'transcript': c.content.transcript,
        });
        await tx.insert('media', {
          'id': c.id,
          'ext': ext,
          'original': 1,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final e in contents.sampleEdits.entries) {
        await import(e.key, {
          if (e.value.title != null) 'title': e.value.title,
          if (e.value.transcript != null) 'transcript': e.value.transcript,
        });
      }
      for (final e in contents.bookmarks.entries) {
        await import(e.key, {'saved': e.value});
      }
      for (final id in contents.archived) {
        final liveSample = samples.contains(id) && !contents.deletedSamples.contains(id);
        if (prepared.containsKey(id) || liveSample) {
          await import(id, {'archived': true});
        }
      }
      for (final id in contents.deletedSamples) {
        await import(id, {'deleted': true});
      }
      await setPref('imported', '1', transaction: tx);
    });
    onEdit?.call();
  }

  @override
  Future<LibraryContents> load() async {
    final (rows, audio) = await db.transaction(
      (tx) async => (await tx.query('operations'), await tx.query('media')),
    );
    final byCard = <String, List<CardRevision>>{};
    for (final row in rows) {
      final op = CardRevision.parse(row['body'] as String);
      (byCard[op.card] ??= []).add(op);
    }
    final state = {for (final e in byCard.entries) e.key: CardHistory(e.value)};
    final media = {for (final r in audio) r['id'] as String: r};
    final cards = <RecordedCard>[],
        deleted = <String>{},
        archived = <String>{},
        bookmarks = <String, bool>{},
        edits = <String, CardTextChanges>{};
    final localPaths = <String, String>{};
    for (final e in state.entries) {
      final id = e.key, h = e.value;
      if (h.deleted) {
        if (samples.contains(id)) deleted.add(id);
        if (media.containsKey(id)) await cleanLocal(id);
        continue;
      }
      if (h.value('saved') case final bool saved) bookmarks[id] = saved;
      if (h.value('archived') == true) archived.add(id);
      if (samples.contains(id)) {
        edits[id] = (
          title: h.value('title') as String?,
          transcript: h.value('transcript') as String?,
        );
        continue;
      }
      final record = h.value('record') as Json?;
      if (record == null) continue;
      final row = media[id];
      if (row != null) {
        final file = audioFile(id, row['ext'] as String);
        if (await file.exists()) localPaths[id] = file.path;
      }
      cards.add(
        RecordedCard(
          id,
          (
            title: h.value('title') as String? ?? '',
            transcript: h.value('transcript') as String? ?? '',
          ),
          DateTime.parse(record['createdAt'] as String).toLocal(),
          record['seconds'] as int,
          localPaths[id] ?? '',
          SpeechCue.read(record['cues']),
        ),
      );
    }
    histories = state;
    cachedAudio
      ..clear()
      ..addAll(localPaths);
    cards.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return (
      cards: cards,
      bookmarks: bookmarks,
      archived: archived,
      deletedSamples: deleted,
      sampleEdits: edits,
    );
  }

  Future<String> fetchAudio(String id, CardCloud cloud) async {
    final h = await _history(db, id);
    if (h.deleted) throw StateError('Deleted');
    final local = cachedAudio[id];
    if (local != null && await File(local).exists()) return local;
    final a = h.value('audio') as Json?;
    if (a == null) throw StateError('Original on another device');
    final ext = a['ext'] as String;
    final file = audioFile(id, ext);
    await file.parent.create(recursive: true);
    final staging = File('${file.path}.${const Uuid().v4()}.part');
    try {
      await cloud.download(a['file'] as String, staging);
      if (await staging.length() != a['size'] ||
          (await sha256.bind(staging.openRead()).first).toString() !=
              a['sha256']) {
        throw const FormatException('Audio checksum mismatch');
      }
      await db.transaction((tx) async {
        if ((await _history(tx, id)).deleted) throw StateError('Deleted');
        await staging.rename(file.path);
        await tx.insert('media', {
          'id': id,
          'ext': ext,
          'original': 0,
          'remote': a['file'],
          'digest': a['sha256'],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      });
      cachedAudio[id] = file.path;
      return file.path;
    } finally {
      if (await staging.exists()) await staging.delete();
    }
  }

  Future<void> publishAudio(String id, Json payload) =>
      db.transaction((tx) async {
        final h = await _history(tx, id);
        if (h.deleted || h.value('audio') != null) return;
        await _change(tx, id, {'audio': payload});
        await tx.update(
          'media',
          {'digest': payload['sha256'], 'session': null},
          where: 'id=?',
          whereArgs: [id],
        );
      });
}
