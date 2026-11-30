import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import 'card_revision.dart';
import 'drive_api.dart';
import 'drive_store.dart';

class CloudCleared implements Exception {
  const CloudCleared();
}

class DriveSync {
  DriveSync(
    this.store,
    this.cloud, {
    required this.active,
    required this.sendAudio,
  });
  final DriveStore store;
  final CardCloud cloud;
  final bool Function() active, sendAudio;
  Database get db => store.db;
  void check() {
    if (!active()) throw const DriveFailure(0, 'paused');
  }

  Future<void> run() async {
    check();
    var anchor = await store.pref('anchor');
    if (anchor != null && await store.pref('anchorVerified') == '1') {
      if (await cloud.info(anchor) == null) throw const CloudCleared();
    } else {
      if (anchor == null) {
        final proposed = await cloud.allocate();
        anchor = await db.transaction<String>((tx) async {
          final row = (await tx.query(
            'preferences',
            where: 'name=?',
            whereArgs: ['anchor'],
          )).firstOrNull;
          if (row != null) return row['value'] as String;
          await store.setPref('anchor', proposed, transaction: tx);
          return proposed;
        });
      }
      check();
      await cloud.put(anchor, {
        'type': 'anchor',
      }, jsonEncode({'version': 1, 'device': store.device}));
      await store.setPref('anchorVerified', '1');
    }
    await pull();
    await store.load();
    if (store.histories.values.any((h) => h.incomplete)) {
      await db.delete('preferences', where: 'name=?', whereArgs: ['cursor']);
      await pull();
    }
    await flush();
    if (sendAudio()) {
      for (final m in await db.query(
        'media',
        where: 'original=1 AND digest IS NULL',
      )) {
        check();
        if (!sendAudio()) break;
        final id = m['id'] as String, ext = m['ext'] as String;
        final state = await store.cardHistory(id);
        if (state.deleted) continue;
        // A second installation may import the same original. Reuse the verified publication.
        final file = store.audioFile(id, ext);
        if (!await file.exists()) {
          throw const FormatException('Missing original audio');
        }
        final digest = (await sha256.bind(file.openRead()).first).toString();
        if (state.value('audio') case final Json existing) {
          if (existing['sha256'] != digest) {
            throw const FormatException('Conflicting original audio');
          }
          await db.update(
            'media',
            {'digest': digest},
            where: 'id=?',
            whereArgs: [id],
          );
          continue;
        }
        final remote = await reserve('media', id);
        await cloud.upload(
          remote,
          {'type': 'audio', 'card': id},
          file,
          m['session'] as String?,
          (s) async {
            await db.update(
              'media',
              {'session': s},
              where: 'id=?',
              whereArgs: [id],
            );
          },
          () => active() && sendAudio(),
        );
        check();
        if (!sendAudio()) break;
        await store.publishAudio(id, {
          'file': remote,
          'ext': ext,
          'size': await file.length(),
          'sha256': digest,
        });
        await flush();
      }
    }
    await pull();
    await store.setPref('lastSync', DateTime.now().toUtc().toIso8601String());
  }

  Future<String> reserve(String table, String id) async {
    var row = (await db.query(
      table,
      columns: ['remote'],
      where: 'id=?',
      whereArgs: [id],
    )).single;
    if (row['remote'] case final String existing) return existing;
    final newId = await cloud.allocate();
    check();
    return db.transaction((tx) async {
      await tx.update(
        table,
        {'remote': newId},
        where: 'id=? AND remote IS NULL',
        whereArgs: [id],
      );
      row = (await tx.query(
        table,
        columns: ['remote'],
        where: 'id=?',
        whereArgs: [id],
      )).single;
      return row['remote'] as String;
    });
  }

  Future<void> flush() async {
    final rows = await db.query('operations', where: 'pending=1');
    // Put deletion records first so nobody needs the history to honor a removal.
    final deleted = <String>{};
    for (final r in rows) {
      final op = CardRevision.parse(r['body'] as String);
      if (op.deleted) deleted.add(op.card);
    }
    for (final r in rows) {
      check();
      final op = CardRevision.parse(r['body'] as String);
      if (!op.deleted &&
          (deleted.contains(op.card) ||
              (await store.cardHistory(op.card)).deleted)) {
        continue;
      }
      final file = await reserve('operations', op.id);
      check();
      await cloud.put(file, {
        'type': op.deleted ? 'delete' : 'op',
        'card': op.card,
        'event': op.id,
      }, r['body'] as String);
      await db.update(
        'operations',
        {'pending': 0},
        where: 'id=?',
        whereArgs: [op.id],
      );
      if (op.deleted) await cleanup(op.card);
    }
    // Complete cleanup after a process exit between the delete acknowledgment and pruning.
    for (final row in await db.rawQuery(
      "SELECT DISTINCT card FROM operations WHERE pending=0 AND kind='delete'",
    )) {
      final card = row['card'] as String;
      if (await store.pref('clean:$card') != '1') await cleanup(card);
    }
  }

  Future<void> cleanup(String card) async {
    final remove = <String>[];
    String? page;
    do {
      check();
      final list = await cloud.files(page: page, card: card);
      for (final f in list.files) {
        if (f.tags['card'] == card &&
            const {'op', 'audio'}.contains(f.tags['type'])) {
          remove.add(f.id);
        }
      }
      page = list.next;
    } while (page != null);
    for (final id in remove) {
      check();
      await cloud.remove(id);
    }
    await store.cleanLocal(card);
    await db.transaction((tx) async {
      await tx.rawDelete(
        "DELETE FROM operations WHERE card=? AND kind!='delete'",
        [card],
      );
      await store.setPref('clean:$card', '1', transaction: tx);
    });
  }

  Future<void> _receive(RemoteFile f) async {
    check();
    final type = f.tags['type'], card = f.tags['card'];
    if (type == 'anchor' || type == null) return;
    if (!const {'op', 'audio', 'delete'}.contains(type)) {
      throw const SyncFormatException();
    }
    if (card == null || !isCardId(card)) {
      throw const FormatException('Invalid cloud card');
    }
    if (type != 'delete' && (await store.cardHistory(card)).deleted) {
      // Only purge after a tombstone is actually present in Drive.
      if (await store.hasPublishedDeletion(card)) {
        await cloud.remove(f.id);
      }
      return;
    }
    if (type == 'audio') return;
    if ((await db.query(
      'operations',
      columns: ['id'],
      where: 'remote=? AND pending=0',
      whereArgs: [f.id],
    )).isNotEmpty) {
      return;
    }
    String text;
    try {
      text = await cloud.read(f.id);
    } on DriveFailure catch (e) {
      if (e.status == 404) return;
      rethrow;
    }
    final op = CardRevision.parse(text);
    if (op.id != f.tags['event'] ||
        op.card != card ||
        op.deleted != (type == 'delete')) {
      throw const FormatException('Mismatched revision');
    }
    await store.applyRemote(op, f.id);
    if (op.deleted) await cleanup(card);
  }

  Future<bool> pull() async {
    var changed = false;
    var cursor = await store.pref('cursor');
    Future<String> scan() async {
      final start = await cloud.cursor();
      String? page;
      do {
        final list = await cloud.files(page: page);
        for (final f in list.files) {
          await _receive(f);
        }
        changed |= list.files.isNotEmpty;
        page = list.next;
      } while (page != null);
      return start;
    }

    cursor ??= await scan();
    var restarted = false;
    while (true) {
      check();
      DrivePage page;
      try {
        page = await cloud.changes(cursor!);
      } on DriveFailure catch (e) {
        if (e.status != 410 || restarted) rethrow;
        cursor = await scan();
        restarted = true;
        continue;
      }
      for (final f in page.files) {
        await _receive(f);
      }
      changed |= page.files.isNotEmpty;
      cursor = page.next ?? page.cursor;
      if (cursor == null) throw const FormatException('Missing change cursor');
      await store.setPref('cursor', cursor);
      if (page.next == null) return changed;
    }
  }

  Future<void> resetAfterWipe() async {
    // A missing marker alone isn't evidence that the user deleted every file.
    // Keep original operation IDs. Other devices may still have those versions.
    await db.transaction((tx) async {
      await tx.delete(
        'preferences',
        where: "name IN ('anchor','anchorVerified','cursor') OR name LIKE 'clean:%'",
      );
      await tx.rawDelete("DELETE FROM operations WHERE kind='audio'");
      await tx.rawUpdate('UPDATE operations SET pending=1, remote=NULL');
      await tx.rawUpdate(
        'UPDATE media SET remote=NULL, session=NULL, digest=NULL, original=1',
      );
    });
  }
}
