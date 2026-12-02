import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:thoughts_aloud/transcript_timing.dart';
import 'package:thoughts_aloud/card_store.dart';
import 'package:thoughts_aloud/cards.dart';
import 'package:thoughts_aloud/sync/caf_playback.dart';
import 'package:thoughts_aloud/sync/card_revision.dart';
import 'package:thoughts_aloud/sync/drive_api.dart';
import 'package:thoughts_aloud/sync/drive_store.dart';
import 'package:thoughts_aloud/sync/drive_sync.dart';
import 'package:thoughts_aloud/voice_media.dart';
import 'package:uuid/uuid.dart';

class MemoryDrive implements CardCloud {
  final items = <String, RemoteFile>{},
      content = <String, List<int>>{},
      journal = <String>[];
  int sequence = 0;
  bool loseReply = false, corrupt = false;
  void write(String id, Map<String, String> tags, List<int> bytes) {
    if (items.containsKey(id)) {
      expect(content[id], bytes);
      return;
    }
    items[id] = RemoteFile(id, tags);
    content[id] = bytes;
    journal.add(id);
  }

  @override
  Future<void> put(String id, Map<String, String> tags, String value) async {
    write(id, tags, utf8.encode(value));
    if (loseReply && tags['type'] == 'op') {
      loseReply = false;
      throw const SocketException('lost response');
    }
  }

  @override
  Future<void> upload(
    String id,
    Map<String, String> tags,
    File f,
    String? session,
    Future<void> Function(String?) checkpoint,
    bool Function() allowed,
  ) async {
    write(id, tags, await f.readAsBytes());
  }

  @override
  Future<void> download(String id, File target) async {
    await target.writeAsBytes(corrupt ? [99] : content[id]!);
  }

  @override
  Future<String> allocate() async => 'file_${++sequence}';
  @override
  Future<String> cursor() async => journal.length.toString();
  @override
  Future<RemoteFile?> info(String id) async => items[id];
  @override
  Future<String> read(String id) async => utf8.decode(content[id]!);
  @override
  Future<void> remove(String id) async {
    items.remove(id);
    content.remove(id);
  }

  @override
  Future<DrivePage> files({String? page, String? card}) async => (
    files: items.values
        .where((f) => card == null || f.tags['card'] == card)
        .toList()
        .reversed
        .toList(),
    next: null,
    cursor: null,
  );
  @override
  Future<DrivePage> changes(String page) async => (
    files: journal.skip(int.parse(page)).map((i) => items[i]).nonNulls.toList(),
    next: null,
    cursor: await cursor(),
  );
}

void main() {
  late Directory home;
  late DriveStore a, b;
  late MemoryDrive cloud;
  late String id;
  var audio = false;
  Future<void> sync(DriveStore s) =>
      DriveSync(s, cloud, active: () => true, sendAudio: () => audio).run();
  setUp(() async {
    sqfliteFfiInit();
    home = await Directory.systemTemp.createTemp('thoughts_drive_');
    a = await DriveStore.open(
      Directory('${home.path}/a'),
      const Uuid().v4(),
      factory: databaseFactoryFfi,
    );
    b = await DriveStore.open(
      Directory('${home.path}/b'),
      const Uuid().v4(),
      factory: databaseFactoryFfi,
    );
    cloud = MemoryDrive();
    id = const Uuid().v4();
    audio = false;
  });
  tearDown(() async {
    await a.db.close();
    await b.db.close();
    await home.delete(recursive: true);
  });
  Future<void> record([List<SpeechCue> cues = const []]) async {
    final draft = await Directory('${home.path}/drafts/$id')
        .create(recursive: true);
    final f = await File('${draft.path}/voice.wav').writeAsBytes([1, 2, 3, 4]);
    await a.save(
      VoiceDraft(id, f.path, cues),
      (title: 'Notes', transcript: 'First'),
      DateTime.utc(2026),
      8,
    );
  }

  test('archive sync preserves offline edits and respects deletion', () async {
    await record();
    await a.bookmark(id, true);
    await sync(a);
    await sync(b);
    final card = (await b.load()).cards.single;
    await a.setArchived(id, true);
    await b.edit(card, (title: null, transcript: 'Offline edit'));
    await sync(b);
    await sync(a);
    await sync(b);
    final archived = await b.load();
    expect(archived.archived, {id});
    expect(archived.bookmarks[id], true);
    expect(archived.cards.single.content.transcript, 'Offline edit');
    await b.setArchived(id, false);
    await sync(b);
    await sync(a);
    expect((await a.load()).archived, isEmpty);
    await b.setArchived(id, true);
    await a.delete(card);
    await sync(a);
    await sync(b);
    expect((await b.load()).cards, isEmpty);
    expect((await b.load()).archived, isEmpty);
  });

  test('speech timestamps sync with card metadata before audio download', () async {
    const cue = SpeechCue('first', 500, 1250);
    await record([cue]);
    await sync(a);
    await sync(b);
    final remote = (await b.load()).cards.single;
    expect(remote.audioPath, isEmpty);
    expect(remote.cues.single.toJson(), cue.toJson());
    await b.edit(remote, (title: null, transcript: 'revision'));
    await sync(b);
    await sync(a);
    final local = (await a.load()).cards.single;
    expect(local.content.transcript, 'revision');
    expect(local.cues.single.toJson(), cue.toJson());
  });

  test('two devices keep concurrent field edits and expose both text versions even after reordered bootstrap', () async {
    await record();
    await sync(a);
    await sync(b);
    final ca = (await a.load()).cards.single,
        cb = (await b.load()).cards.single;
    await a.edit(ca, (title: 'From phone', transcript: null));
    await b.bookmark(id, true);
    await sync(a);
    await sync(b);
    await sync(a);
    expect((await a.load()).bookmarks[id], true);
    expect((await b.load()).cards.single.content.title, 'From phone');
    final baseA = a.editVersions(id), baseB = b.editVersions(id);
    await a.edit(ca, (title: null, transcript: 'A'), base: baseA);
    await b.edit(cb, (title: null, transcript: 'B'), base: baseB);
    await sync(b);
    await sync(a);
    await sync(b);
    expect(
      (await a.cardHistory(id)).choices('transcript'),
      unorderedEquals(['A', 'B']),
    );
    await a.load();
    await a.edit(ca, (
      title: null,
      transcript: 'Merged',
    ), base: a.editVersions(id));
    await sync(a);
    await sync(b);
    expect((await b.cardHistory(id)).choices('transcript'), ['Merged']);
    expect(cloud.items.values.where((f) => f.tags['type'] == 'audio'), isEmpty);
  });
  test('lost response reuses file ID; audio is opt-in, integrity checked and cached', () async {
    await record();
    cloud.loseReply = true;
    await expectLater(sync(a), throwsA(isA<SocketException>()));
    await sync(a);
    await sync(b);
    expect(cloud.items.values.where((f) => f.tags['type'] == 'op').length, 1);
    expect((await b.load()).cards.single.audioPath, isEmpty);
    audio = true;
    await sync(a);
    await sync(b);
    await b.load();
    cloud.corrupt = true;
    await expectLater(b.fetchAudio(id, cloud), throwsFormatException);
    expect((await b.load()).cards.single.audioPath, isEmpty);
    cloud.corrupt = false;
    final f = File(await b.fetchAudio(id, cloud));
    expect(await f.readAsBytes(), [1, 2, 3, 4]);
    expect((await b.load()).cards.single.audioPath, f.path);
    await sync(b);
    expect(
      cloud.items.values.where((f) => f.tags['type'] == 'audio').length,
      1,
    );
  });
  test('delete prunes data, preserves unsent text for explicit recovery, and never resurrects the UUID', () async {
    audio = true;
    await record();
    await sync(a);
    await sync(b);
    final cp = (await b.load()).cards.single;
    await b.edit(cp, (title: null, transcript: 'Offline text'));
    await a.delete((await a.load()).cards.single);
    await sync(a);
    await sync(b);
    expect((await b.load()).cards, isEmpty);
    expect(
      cloud.items.values
          .where((f) => f.tags['card'] == id)
          .map((f) => f.tags['type']),
      ['delete'],
    );
    final rescued = (await b.db.query('recovered')).single;
    expect(rescued['transcript'], 'Offline text');
    await b.recover(rescued['id'] as String, keep: true);
    await sync(b);
    await sync(a);
    final copy = (await a.load()).cards.single;
    expect(copy.id, isNot(id));
    expect(copy.content.transcript, 'Offline text');
  });
  test('manual cloud clearing blocks uploads until reset, another account has a separate library', () async {
    await record();
    await sync(a);
    await a.load();
    cloud.items.clear();
    cloud.content.clear();
    cloud.journal.clear();
    await expectLater(sync(a), throwsA(isA<CloudCleared>()));
    expect(cloud.items, isEmpty);
    await DriveSync(
      a,
      cloud,
      active: () => true,
      sendAudio: () => false,
    ).resetAfterWipe();
    await sync(a);
    final alternate = MemoryDrive();
    await DriveSync(
      b,
      alternate,
      active: () => true,
      sendAudio: () => false,
    ).run();
    expect((await b.load()).cards, isEmpty);
    expect(
      alternate.items.values.where((f) => f.tags['type'] == 'op'),
      isEmpty,
    );
    expect((await a.load()).cards.single.id, id);
  });
  test(
    'legacy import preserves IDs, local audio and sample overrides on retry',
    () async {
      final original = await File('${home.path}/legacy.wav')
          .writeAsBytes([4, 5]);
      final LibraryContents snapshot = (
        cards: [
          RecordedCard(
            id,
            (title: 'Existing', transcript: 'Keep me'),
            DateTime.utc(2026),
            6,
            original.path,
          ),
        ],
        bookmarks: {id: true, 'sample-ideas': false},
        archived: {id, 'sample-walk'},
        sampleEdits: {'sample-walk': (title: null, transcript: 'My walk')},
        deletedSamples: {'sample-meeting'},
      );
      await a.importLegacy(snapshot);
      final count = (await a.db.query('operations')).length;
      await a.importLegacy(snapshot);
      expect((await a.db.query('operations')).length, count);
      await sync(a);
      await sync(b);
      final copy = await b.load();
      expect(copy.cards.single.id, id);
      expect(copy.cards.single.content.transcript, 'Keep me');
      expect(copy.cards.single.audioPath, isEmpty);
      expect(copy.bookmarks, snapshot.bookmarks);
      expect(copy.archived, snapshot.archived);
      expect(
        copy.sampleEdits['sample-walk'],
        snapshot.sampleEdits['sample-walk'],
      );
      expect(copy.deletedSamples, snapshot.deletedSamples);
      expect(await original.readAsBytes(), [4, 5]);
      expect(
        await File((await a.load()).cards.single.audioPath).readAsBytes(),
        [4, 5],
      );
    },
  );

  test('newer revision waits for its missing parent and ignores duplicate deliveries', () {
    final device = const Uuid().v4();
    final first = CardRevision.local(id, device, {'title': 'Old'}, {});
    final next = CardRevision.local(
      id,
      device,
      {'title': 'New'},
      {
        'title': [first.id],
      },
    );
    expect(CardHistory([next]).incomplete, isTrue);
    expect(CardHistory([next, first, next]).choices('title'), ['New']);
  });

  test('concurrent archive wins until an unarchive observes both revisions', () {
    final archived = CardRevision.local(id, a.device, {'archived': true}, {});
    final restored = CardRevision.local(id, b.device, {'archived': false}, {});
    expect(archived.toJson()['version'], 2);
    final bookmark = CardRevision.local(id, a.device, {'saved': true}, {});
    expect(bookmark.toJson()['version'], 1);
    final concurrent = CardHistory([restored, archived]);
    expect(concurrent.value('archived'), true);
    final resolved = CardRevision.local(
      id, b.device, {'archived': false}, concurrent.versions,
    );
    expect(CardHistory([resolved]).incomplete, isTrue);
    final history = CardHistory([resolved, restored, archived, resolved]);
    expect(history.value('archived'), false);
    expect(history.versions['archived'], [resolved.id]);
  });
  test('iOS-style floating point CAF becomes signed PCM WAV without changing the original', () async {
    final data = BytesBuilder();
    void text(String s) => data.add(ascii.encode(s));
    void add(int size, void Function(ByteData) set) {
      final b = ByteData(size);
      set(b);
      data.add(b.buffer.asUint8List());
    }

    text('caff');
    add(4, (b) => b.setUint16(0, 1));
    text('desc');
    add(8, (b) => b.setInt64(0, 32));
    add(8, (b) => b.setFloat64(0, 16000));
    text('lpcm');
    for (final value in [3, 4, 1, 1, 32]) {
      add(4, (b) => b.setUint32(0, value));
    }
    text('data');
    add(8, (b) => b.setInt64(0, 16));
    add(4, (_) {});
    for (final v in [-1.0, 0.0, 0.5]) {
      add(4, (b) => b.setFloat32(0, v, Endian.little));
    }
    final bytes = data.takeBytes(),
        input = await File('${home.path}/test.caf').writeAsBytes(bytes);
    final out = await File(await playableCaf(input)).readAsBytes(),
        view = ByteData.sublistView(out);
    expect(ascii.decode(out.sublist(0, 4)), 'RIFF');
    expect(view.getUint32(40, Endian.little), 6);
    expect(
      [
        for (var off = 44; off < 50; off += 2)
          view.getInt16(off, Endian.little),
      ],
      [-32768, 0, 16384],
    );
    expect(await input.readAsBytes(), bytes);
  });
}
