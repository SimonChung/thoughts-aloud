import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:thoughts_aloud/card_store.dart';
import 'package:thoughts_aloud/cards.dart';
import 'package:thoughts_aloud/l10n/generated/app_localizations_en.dart';
import 'package:thoughts_aloud/l10n/generated/app_localizations_zh.dart';
import 'package:thoughts_aloud/voice_media.dart';

void main() {
  test('編輯舊版錄音卡後重開仍保留音檔、排序與收藏，可以清空逐字稿', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    for (final id in ['older', 'newer']) {
      final dir = await Directory('${root.path}/$id').create();
      await File('${dir.path}/voice.wav').writeAsBytes([1, 2, 3]);
      final day = id == 'older' ? '25' : '26';
      await File('${dir.path}/card.json').writeAsString(
        '{"title":"$id","transcript":"原文","createdAt":"2026-11-${day}T00:00:00Z","seconds":7,"audio":"voice.wav"}',
      );
    }
    final store = CardStore(directory: root);
    final library = CardLibrary(store);
    await library.load();
    final card = library.cardById('older')!;
    await library.toggleBookmark(card);
    await library.updateText(card, (title: '新版標題', transcript: ''));
    final data = await CardStore(directory: root).load();
    expect(data.cards.map((c) => c.id), ['newer', 'older']);
    final edited = data.cards.last;
    expect(edited.content, (title: '新版標題', transcript: ''));
    expect(edited.createdAt.toUtc(), DateTime.utc(2026, 11, 25));
    expect(edited.seconds, 7);
    expect(edited.audioPath, '${root.path}/older/voice.wav');
    expect(await File(edited.audioPath).readAsBytes(), [1, 2, 3]);
    expect(data.bookmarks, {'older': true});
  });

  test('範例卡片只保留改寫的欄位，重開與切換語言仍正確，刪除會清除修改', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final store = CardStore(directory: root);
    final library = CardLibrary(store);
    await library.load();
    await library.updateText(library.cardById('sample-ideas')!, (
      title: '我的標題',
      transcript: null,
    ));
    final reopened = CardLibrary(CardStore(directory: root));
    await reopened.load();
    final edited = reopened.cardById('sample-ideas')!;
    final en = AppLocalizationsEn();
    final zh = AppLocalizationsZh();
    expect(edited.text(en), (title: '我的標題', transcript: en.ideasText));
    expect(edited.text(zh), (title: '我的標題', transcript: zh.ideasText));
    expect(reopened.isSaved(edited), isTrue);
    await reopened.delete(edited);
    expect((await store.load()).sampleEdits, isEmpty);
    await library.load();
    expect(library.cardById('sample-ideas'), isNull);
  });

  test('封存錄音與範例後重開保留內容與書籤，相關卡片隱藏封存項目', () async {
    final directory = await Directory.systemTemp.createTemp();
    addTearDown(() => directory.delete(recursive: true));
    final root = await Directory('${directory.path}/library').create();
    final store = CardStore(directory: root);
    final audio = await File('${directory.path}/draft/voice.wav')
        .create(recursive: true);
    await audio.writeAsBytes([2, 4]);
    final recording = await store.save(
      VoiceDraft('recorded', audio.path),
      (title: 'Walk', transcript: 'Outside'),
      DateTime.utc(2026),
      4,
    );
    final library = CardLibrary(store);
    await library.load();
    await library.toggleBookmark(recording);
    final sample = library.cardById('sample-walk')!;
    await library.setArchived(recording, true);
    await library.setArchived(sample, true);
    final reopened = CardLibrary(CardStore(directory: root));
    await reopened.load();
    final strings = AppLocalizationsEn();
    expect(reopened.search('Outside', strings), isEmpty);
    expect(reopened.related(reopened.cardById('sample-morning')!), isEmpty);
    expect(
      reopened
          .search('', strings, filter: LibraryFilter.archived)
          .map((c) => c.id),
      ['recorded', sample.id],
    );
    expect(await File(recording.audioPath).readAsBytes(), [2, 4]);
    await reopened.setArchived(recording, false);
    await reopened.delete(sample);
    await library.load();
    expect(
      library.search('Outside', strings, filter: LibraryFilter.saved).single.id,
      recording.id,
    );
    expect((await store.load()).archived, isEmpty);
  });

  test('重新開啟卡片匣保留錄音、原文、排序與收藏；失敗的錄音不會入匣', () async {
    final sandbox = await Directory.systemTemp.createTemp();
    addTearDown(() => sandbox.delete(recursive: true));
    final root = await Directory('${sandbox.path}/library').create();
    final store = CardStore(directory: root);
    final date = DateTime.utc(2026, 11, 26);
    for (final id in ['a', 'b', 'empty']) {
      final dir = await Directory('${sandbox.path}/drafts/$id')
          .create(recursive: true);
      final file = await File('${dir.path}/voice.wav')
          .writeAsBytes(id == 'empty' ? [] : [1, 2, 3]);
      final save = store.save(
        VoiceDraft(id, file.path),
        (title: id, transcript: '原文'),
        id == 'a' ? date : date.add(const Duration(hours: 1)),
        5,
      );
      if (id == 'empty') {
        await expectLater(save, throwsFormatException);
      } else {
        await save;
        expect(await dir.exists(), isFalse);
      }
    }
    await Future.wait([
      store.bookmark('sample-ideas', false),
      store.bookmark('a', true),
    ]);
    final restored = await CardStore(directory: root).load();
    expect(restored.cards.map((c) => c.id), ['b', 'a']);
    expect(restored.cards.last.content.transcript, '原文');
    expect(await File(restored.cards.last.audioPath).readAsBytes(), [1, 2, 3]);
    expect(restored.bookmarks, {'sample-ideas': false, 'a': true});
  });

  test('刪除會清除音檔、逐字稿與收藏，啟動時接續中斷的刪除並保留其他卡片', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final store = CardStore(directory: root);
    // This is the on-disk format used in 0.1.0.
    for (final id in ['remove', 'interrupted', 'keep']) {
      final dir = await Directory('${root.path}/$id').create();
      await File('${dir.path}/voice.wav').writeAsBytes([1, 2, 3]);
      await File('${dir.path}/card.json').writeAsString(
        '{"title":"$id","transcript":"words","createdAt":"2026-11-26T00:00:00Z","seconds":1,"audio":"voice.wav"}',
      );
      await store.bookmark(id, true);
    }
    final original = await store.load();
    await store.delete(original.cards.singleWhere((c) => c.id == 'remove'));
    expect(await Directory('${root.path}/remove').exists(), isFalse);
    expect(await Directory('${root.path}/deleted/remove').exists(), isFalse);
    await Directory('${root.path}/interrupted')
        .rename('${root.path}/deleted/interrupted');

    final library = CardLibrary(store);
    final strings = AppLocalizationsEn();
    await library.load();
    final sample = library
        .search('Good ideas', strings, filter: LibraryFilter.saved)
        .single;
    await store.bookmark(sample.id, true);
    await library.delete(sample);
    final reopened = CardLibrary(CardStore(directory: root));
    await reopened.load();
    expect(reopened.search('Good ideas', strings), isEmpty);
    expect(
      reopened.search('', strings, filter: LibraryFilter.saved).single.id,
      'keep',
    );
    final restored = await store.load();
    expect(restored.cards.single.id, 'keep');
    expect(restored.bookmarks, {'keep': true});
    expect(await File(restored.cards.single.audioPath).readAsBytes(), [
      1,
      2,
      3,
    ]);
    expect(
      await Directory('${root.path}/deleted/interrupted').exists(),
      isFalse,
    );
  });
}
