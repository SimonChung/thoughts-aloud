import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoughts_aloud/app_language.dart';
import 'package:thoughts_aloud/l10n/l10n.dart';
import 'package:thoughts_aloud/main.dart';
import 'package:thoughts_aloud/network_policy.dart';
import 'package:thoughts_aloud/gemini_api.dart';
import 'package:thoughts_aloud/gemini_settings.dart';
import 'package:thoughts_aloud/cards.dart';
import 'package:thoughts_aloud/card_store.dart';
import 'package:thoughts_aloud/voice_media.dart';
import 'package:thoughts_aloud/transcript_timing.dart';

class MemoryStore extends CardStore {
  final cards = <RecordedCard>[];
  final bookmarks = <String, bool>{};
  final archived = <String>{};
  final deletedSamples = <String>{};
  final sampleEdits = <String, CardTextChanges>{};
  bool failUpdate = false;
  bool failDelete = false;

  @override
  Future<LibraryContents> load() async => (
    cards: cards,
    bookmarks: bookmarks,
    archived: archived,
    deletedSamples: deletedSamples,
    sampleEdits: sampleEdits,
  );

  @override
  Future<void> updateText(VoiceCard card) async {
    if (failUpdate) throw StateError('Storage unavailable');
    switch (card) {
      case RecordedCard():
        cards[cards.indexWhere((other) => other.id == card.id)] = card;
      case SampleCard():
        sampleEdits[card.id] = card.edits;
    }
  }

  @override
  Future<void> delete(VoiceCard card) async {
    if (failDelete) throw StateError('Storage unavailable');
    if (card is RecordedCard) {
      cards.remove(card);
    } else {
      deletedSamples.add(card.id);
    }
    bookmarks.remove(card.id);
    archived.remove(card.id);
  }

  @override
  Future<void> bookmark(String id, bool saved) async => bookmarks[id] = saved;

  @override
  Future<void> setArchived(String id, bool value) async {
    if (failUpdate) throw StateError('Storage unavailable');
    if (value) {
      archived.add(id);
    } else {
      archived.remove(id);
    }
  }

  @override
  Future<RecordedCard> save(
    VoiceDraft draft,
    CardText text,
    DateTime date,
    int seconds,
  ) async {
    final card = RecordedCard(draft.id, text, date, seconds, draft.path);
    cards.add(card);
    return card;
  }
}

Future<void> launch(
  WidgetTester tester, {
  Size size = const Size(393, 852),
  double scale = 1,
  bool micAllowed = true,
  Completer<String?>? setup,
  List<String?>? recordingLocales,
  GeminiApi? geminiApi,
  Future<String> Function(String)? suggestTitle,
  String recognized = '在窗邊聽見旋律。',
  String Function(String method)? recognition,
  bool finalizingSpeech = false,
  List<String>? calls,
  MemoryStore? store,
  Locale locale = const Locale.fromSubtags(
    languageCode: 'zh',
    scriptCode: 'Hant',
    countryCode: 'TW',
  ),
}) async {
  tester.platformDispatcher.localesTestValue = [locale];
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final clock = tester.binding.clock;
  DateTime? start;
  var recorded = Duration.zero;
  var playerPosition = 0;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(voiceChannel, (
    call,
  ) async {
    calls?.add(call.method);
    switch (call.method) {
      case 'suggestCardTitle':
        return suggestTitle!(call.arguments['transcript'] as String);
      case 'cancelCardTitle':
        return null;
      case 'access':
        return micAllowed;
      case 'prepareSpeech':
        return setup != null
            ? await setup.future
            : (call.arguments['locale'] == 'zh-TW' ? 'cmn-Hant-TW' : 'en-US');
      case 'skipSpeechSetup':
        if (setup != null && !setup.isCompleted) setup.complete(null);
        return null;
      case 'draft':
        return {'id': 'test-id', 'path': '/draft/voice.wav'};
      case 'play':
        playerPosition = call.arguments['position'];
        return null;
      case 'player':
        return {'position': playerPosition += 200, 'playing': true};
      case 'discard':
      case 'stopPlayer':
        return null;
      case 'start':
        recordingLocales?.add(call.arguments['locale'] as String?);
        start ??= clock.now();
      case 'pause':
      case 'finish':
        if (start != null) recorded += clock.now().difference(start!);
        start = null;
      case 'status':
        break;
      default:
        throw StateError(call.method);
    }
    final elapsed =
        recorded +
        (start == null ? Duration.zero : clock.now().difference(start!));
    return {
      'milliseconds': elapsed.inMilliseconds,
      'running': start != null,
      'level': 0.3,
      'text': recognition?.call(call.method) ?? recognized,
      'transcribing':
          recognized.isNotEmpty && (start != null || finalizingSpeech),
    };
  });
  await tester.pumpWidget(
    ThoughtsAloudApp(
      store: store ?? MemoryStore(),
      geminiApi: geminiApi,
      initialLanguage: await AppLanguage.load(),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> openCardActions(WidgetTester tester) async {
  final strings = tester.element(find.byIcon(Icons.more_vert)).l10n;
  await tap(tester, find.byTooltip(strings.cardActions));
}

Future<void> chooseCardAction(WidgetTester tester, String label) async {
  await openCardActions(tester);
  await tap(tester, find.widgetWithText(MenuItemButton, label));
}

Future<void> expectBookmarked(WidgetTester tester) async {
  await openCardActions(tester);
  expect(find.widgetWithText(MenuItemButton, '取消收藏'), findsOneWidget);
  await tester.tapAt(const Offset(12, 12));
  await tester.pumpAndSettle();
  expect(find.byType(MenuItemButton), findsNothing);
}

class FakeGemini extends Fake implements GeminiApi {
  final requests = <({String key, String model, String text})>[];
  Completer<String>? pending;
  GeminiFailure? failure;

  @override
  Future<List<String>> models(String key) async => [
    defaultGeminiModel,
    'gemini-test-model',
  ];

  @override
  Future<String> title(String key, String model, String transcript) async {
    requests.add((key: key, model: model, text: transcript));
    if (failure case final error?) throw error;
    return pending?.future ?? Future.value('下週再評估');
  }
}

void main() {
  testWidgets('介面語言可立即切換、重啟保留，並可恢復跟隨系統', (tester) async {
    String? saved;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      languageChannel,
      (call) async {
        if (call.method == 'read') return saved;
        saved = call.arguments as String?;
        return null;
      },
    );
    await launch(tester, size: const Size(320, 568), scale: 2);
    await tap(tester, find.byTooltip('設定'));
    expect(find.text('跟隨系統'), findsOneWidget);
    await tap(tester, find.text('介面語言'));
    await tap(tester, find.text('English'));
    expect(saved, 'en');
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await launch(tester, locale: const Locale('zh', 'TW'));
    expect(find.text('My cards'), findsOneWidget);
    tester.platformDispatcher.localesTestValue = [const Locale('en')];
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Settings'));
    await tap(tester, find.text('App language'));
    await tap(tester, find.text('繁體中文'));
    expect(saved, 'zh-Hant');
    expect(find.text('設定'), findsOneWidget);
    await tap(tester, find.text('介面語言'));
    await tap(tester, find.text('跟隨系統'));
    expect(saved, isNull);
    expect(find.text('Follow system'), findsOneWidget);
    tester.platformDispatcher.localesTestValue = [const Locale('zh', 'TW')];
    await tester.pumpAndSettle();
    expect(find.text('跟隨系統'), findsOneWidget);
  });

  testWidgets('未知語言會跟隨系統，儲存失敗時保留原選擇並可重試', (tester) async {
    var failWrite = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      languageChannel,
      (call) async {
        if (call.method == 'read') return 'unknown';
        if (failWrite) throw PlatformException(code: 'storage');
        return null;
      },
    );
    await launch(tester, locale: const Locale('en'));
    await tap(tester, find.byTooltip('Settings'));
    await tap(tester, find.text('App language'));
    await tap(tester, find.text('繁體中文'));
    expect(find.text('Follow system'), findsOneWidget);
    expect(
      find.text('Couldn’t save the language setting. Try again.'),
      findsOneWidget,
    );
    failWrite = false;
    await tap(tester, find.text('App language'));
    await tap(tester, find.text('繁體中文'));
    expect(find.text('設定'), findsOneWidget);
  });

  testWidgets('行動網路設定預設關閉，變更後重新開啟仍生效', (tester) async {
    var saved = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      networkChannel,
      (call) async {
        switch (call.method) {
          case 'route':
            return 'cellular';
          case 'readMobileData':
            return saved;
          case 'setMobileData':
            saved = call.arguments as bool;
        }
        return null;
      },
    );
    Future<void> openSettings() async {
      await launch(tester);
      await tap(tester, find.byTooltip('設定'));
    }

    final toggle = find.widgetWithText(SwitchListTile, '允許使用行動網路');
    await openSettings();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tap(tester, toggle);
    expect(saved, isTrue);
    await tester.pumpWidget(const SizedBox());
    await openSettings();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tap(tester, toggle);
    expect(saved, isFalse);
  });

  testWidgets(
    '設定個人金鑰與模型，僅在手動要求時送出最新逐字稿，採用後儲存',
    (tester) async {
      String? persisted;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        geminiStorage,
        (call) async {
          switch (call.method) {
            case 'read':
              return persisted;
            case 'write':
              persisted = call.arguments as String;
            case 'remove':
              persisted = null;
          }
          return null;
        },
      );
      final api = FakeGemini();
      final store = MemoryStore();
      await store.save(
        VoiceDraft('one', '/original.wav'),
        (title: '舊標題', transcript: '週五上線'),
        DateTime(2026),
        10,
      );
      await launch(tester, store: store, geminiApi: api);
      await tap(tester, find.byTooltip('設定'));
      expect(find.widgetWithText(SwitchListTile, '允許使用行動網路'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tap(tester, find.text('啟用 Gemini'));
      expect(find.text('Gemini 設定'), findsOneWidget);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
      await tap(tester, find.text('啟用 Gemini'));
      await tester.enterText(find.byType(TextField), 'test-only-key');
      await tap(tester, find.text('載入模型清單'));
      await tap(tester, find.byType(DropdownButton<String>));
      await tap(tester, find.text('gemini-test-model').last);
      await tap(tester, find.text('測試連線'));
      expect(api.requests.single, (
        key: 'test-only-key',
        model: 'gemini-test-model',
        text: geminiConnectionSample,
      ));
      await tap(tester, find.text('儲存變更'));
      expect(jsonDecode(persisted!)['enabled'], true);
      expect(find.text('設定'), findsOneWidget);

      // Start with a fresh settings controller backed by the same stored values.
      await tester.pumpWidget(const SizedBox());
      await launch(tester, store: store, geminiApi: api);
      await tap(tester, find.byTooltip('設定'));
      await tap(tester, find.text('啟用 Gemini'));
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(find.text('gemini-test-model'), findsOneWidget);
      await tap(tester, find.byTooltip('返回'));
      await tap(tester, find.byTooltip('返回'));
      await tap(tester, find.text('舊標題'));
      await chooseCardAction(tester, '編輯卡片');
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.last, '已改為下週一再評估。');
      expect(api.requests.length, 1);
      api.pending = Completer<String>();
      await tap(tester, find.text('用 Gemini 建議標題'));
      expect(api.requests.last.text, '已改為下週一再評估。');
      await tester.enterText(fields.last, '更正，下週三再評估。');
      api.pending!.complete('過時的建議');
      api.pending = null;
      await tester.pumpAndSettle();
      expect(find.textContaining('過時的建議'), findsNothing);
      api.failure = GeminiFailure.quota;
      await tap(tester, find.text('用 Gemini 建議標題'));
      expect(find.textContaining('已達 Gemini 配額'), findsOneWidget);
      api.failure = null;
      await tap(tester, find.text('用 Gemini 建議標題'));
      expect(api.requests.last, (
        key: 'test-only-key',
        model: 'gemini-test-model',
        text: '更正，下週三再評估。',
      ));
      expect(
        tester.widget<TextFormField>(fields.first).controller!.text,
        '舊標題',
      );
      expect(store.cards.single.content.title, '舊標題');
      await tap(tester, find.text('採用「下週再評估」'));
      await tap(tester, find.text('儲存變更'));
      expect(store.cards.single.content.title, '下週再評估');
      await tap(tester, find.byTooltip('返回'));
      await tap(tester, find.byTooltip('設定'));
      await tap(tester, find.text('啟用 Gemini'));
      await tap(tester, find.text('移除已儲存的金鑰'));
      expect(persisted, isNull);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('iOS 完稿後建議標題，採用前可編輯，舊稿的建議會失效', (tester) async {
    final requests = <String>[];
    final first = Completer<String>();
    final store = MemoryStore();
    await launch(
      tester,
      store: store,
      suggestTitle: (text) {
        requests.add(text);
        return requests.length == 1 ? first.future : Future.value('下週一再評估');
      },
    );
    await tap(tester, find.text('開始錄音'));
    await tester.pump(const Duration(seconds: 2));
    await tap(tester, find.text('完成錄音'));
    expect(requests, ['在窗邊聽見旋律。']);
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.last, '原訂週五上線，最後取消，下週一再評估。');
    first.complete('窗邊的旋律');
    await tester.pumpAndSettle();
    expect(find.text('採用「窗邊的旋律」'), findsNothing);
    await tap(tester, find.text('用 Apple 本機模型建議標題'));
    expect(requests.last, '原訂週五上線，最後取消，下週一再評估。');
    expect(
      tester.widget<TextFormField>(fields.first).controller!.text,
      '在窗邊聽見旋律。',
    );
    await tap(tester, find.text('採用「下週一再評估」'));
    await tap(tester, find.text('儲存卡片'));
    expect(store.cards.single.content.title, '下週一再評估');
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('卡片可展開整段估計時間，並對照人工改寫的逐字稿', (tester) async {
    final store = MemoryStore();
    store.cards.add(
      RecordedCard(
        'timed',
        (title: '今天的筆記', transcript: '修改後的文字'),
        DateTime(2026),
        3,
        '/recorded/voice.wav',
        const [SpeechCue('原本的語音', 500, 2200, estimated: true)],
      ),
    );
    await launch(tester, store: store);
    await tap(tester, find.text('今天的筆記'));
    await tap(tester, find.text('整段語音時間（估計）'));
    expect(find.text('00:00.500 – 00:02.200   原本的語音'), findsOneWidget);
    expect(find.text('修改後的文字'), findsOneWidget);
  });

  testWidgets('逐詞時間戳只標記估計的開口時間，後續詞仍顯示移位後的時間', (tester) async {
    final store = MemoryStore();
    store.cards.add(
      RecordedCard(
        'mixed',
        (title: '開口測試', transcript: '你好世界'),
        DateTime(2026),
        3,
        '/recorded/voice.wav',
        const [
          SpeechCue('你好', 500, null, estimated: true),
          SpeechCue('世界', 1200, null),
        ],
      ),
    );
    await launch(tester, store: store);
    await tap(tester, find.text('開口測試'));
    await tap(tester, find.text('原始語音時間戳'));
    expect(find.text('≈ 00:00.500   你好\n00:01.200   世界'), findsOneWidget);
  });

  testWidgets('卡片詳情的五個操作集中在同一選單，窄螢幕放大字級仍能選取', (tester) async {
    await launch(tester, size: const Size(320, 568), scale: 2);
    final card = find.text('把散步留在行事曆裡');
    await tester.scrollUntilVisible(card, 200);
    await tap(tester, card);
    expect(find.text('封存卡片'), findsNothing);
    await tap(tester, find.byTooltip('卡片操作'));
    expect(find.byType(MenuItemButton), findsNWidgets(5));
    for (final label in ['編輯卡片', '分享逐字稿', '加入收藏', '封存卡片', '刪除卡片']) {
      expect(find.widgetWithText(MenuItemButton, label), findsOneWidget);
    }
    await tap(tester, find.widgetWithText(MenuItemButton, '加入收藏'));
    await expectBookmarked(tester);
    await chooseCardAction(tester, '取消收藏');
    await openCardActions(tester);
    expect(find.widgetWithText(MenuItemButton, '加入收藏'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsNothing);
    expect(find.byTooltip('卡片操作'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('分享編輯後的標題和多行逐字稿，空白逐字稿無法分享', (tester) async {
    final store = MemoryStore();
    await store.save(
      VoiceDraft('share', '/share/voice.wav'),
      (title: '分享測試', transcript: ''),
      DateTime(2026),
      5,
    );
    await launch(tester, store: store);
    final shared = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('io.github.simonchung.thoughts_aloud/share'),
      (call) async {
        shared.add(call);
        return null;
      },
    );
    await tap(tester, find.text('分享測試'));
    await openCardActions(tester);
    expect(
      tester
          .widget<MenuItemButton>(find.widgetWithText(MenuItemButton, '分享逐字稿'))
          .onPressed,
      isNull,
    );
    await tap(tester, find.widgetWithText(MenuItemButton, '編輯卡片'));
    await tester.enterText(find.byType(TextFormField).first, '新標題');
    await tester.enterText(
      find.byType(TextFormField).last,
      '第一行\nSecond line 🎙️',
    );
    await tap(tester, find.text('儲存變更'));
    await chooseCardAction(tester, '分享逐字稿');
    expect(shared.single.method, 'shareText');
    expect(shared.single.arguments, {
      'text': '新標題\n\n第一行\nSecond line 🎙️',
      'x': isA<double>(),
      'y': isA<double>(),
    });
    expect(find.byTooltip('卡片操作'), findsOneWidget);
  });

  testWidgets('編輯已收藏的錄音卡可以取消、驗證標題、重試並依新逐字稿搜尋', (tester) async {
    final store = MemoryStore();
    final calls = <String>[];
    await store.save(
      VoiceDraft('recorded', '/recorded/voice.wav'),
      (title: '修改前', transcript: '舊逐字稿'),
      DateTime(2026),
      12,
    );
    await store.bookmark('recorded', true);
    await launch(tester, store: store, calls: calls);
    await tap(tester, find.widgetWithText(ChoiceChip, '收藏'));
    await tap(tester, find.text('修改前'));
    await tap(tester, find.byTooltip('播放錄音'));
    await chooseCardAction(tester, '編輯卡片');
    final fields = find.byType(TextFormField);
    expect(tester.widget<TextFormField>(fields.first).controller!.text, '修改前');
    expect(tester.widget<TextFormField>(fields.last).controller!.text, '舊逐字稿');
    await tester.enterText(fields.first, '放棄的修改');
    await tap(tester, find.byTooltip('返回'));
    expect(find.text('修改前'), findsOneWidget);
    await chooseCardAction(tester, '編輯卡片');
    await tester.enterText(fields.first, ' ');
    await tap(tester, find.text('儲存變更'));
    expect(find.text('請填寫卡片標題。'), findsOneWidget);
    await tester.enterText(fields.first, '修改後');
    await tester.enterText(fields.last, '新的關鍵字');
    store.failUpdate = true;
    await tap(tester, find.text('儲存變更'));
    expect(find.text('未能儲存變更，請再試一次。'), findsOneWidget);
    expect(store.cards.single.content.title, '修改前');
    store.failUpdate = false;
    await tap(tester, find.text('儲存變更'));
    expect(find.text('修改後'), findsOneWidget);
    expect(find.text('新的關鍵字'), findsOneWidget);
    expect(find.byTooltip('播放錄音'), findsOneWidget);
    await expectBookmarked(tester);
    expect(calls, containsAllInOrder(['play', 'stopPlayer']));
    expect(calls, isNot(contains('start')));
    await tap(tester, find.byTooltip('返回'));
    await tap(tester, find.byTooltip('搜尋卡片'));
    await tester.enterText(find.byType(TextField), '舊逐字稿');
    await tester.pumpAndSettle();
    expect(find.text('修改後'), findsNothing);
    await tester.enterText(find.byType(TextField), '新的關鍵字');
    await tester.pumpAndSettle();
    expect(find.text('修改後'), findsOneWidget);
    expect(find.text('5 張卡片'), findsOneWidget);
  });

  testWidgets('刪除播放中的錄音卡可以取消、失敗可重試，成功後更新收藏與搜尋', (tester) async {
    final store = MemoryStore();
    final calls = <String>[];
    const title = '測試錄音卡';
    await store.save(
      VoiceDraft('recorded', '/recorded/voice.wav'),
      (title: title, transcript: '搜尋這段原音'),
      DateTime(2026),
      10,
    );
    await store.bookmark('recorded', true);
    await launch(tester, store: store, calls: calls);
    await tap(tester, find.widgetWithText(ChoiceChip, '收藏'));
    await tap(tester, find.byTooltip('搜尋卡片'));
    await tester.enterText(find.byType(TextField), '搜尋這段原音');
    await tester.pumpAndSettle();
    await tap(tester, find.text(title));
    await tap(tester, find.byTooltip('播放錄音'));
    await chooseCardAction(tester, '刪除卡片');
    expect(find.text('刪除「$title」？'), findsOneWidget);
    expect(calls, containsAllInOrder(['play', 'stopPlayer']));
    await tap(tester, find.text('取消'));
    await expectBookmarked(tester);
    store.failDelete = true;
    await chooseCardAction(tester, '刪除卡片');
    await tap(tester, find.text('刪除卡片'));
    expect(find.text('未能刪除卡片，請再試一次。'), findsOneWidget);
    expect(store.cards, hasLength(1));
    store.failDelete = false;
    await chooseCardAction(tester, '刪除卡片');
    await tap(tester, find.text('刪除卡片'));
    expect(find.text('4 張卡片'), findsOneWidget);
    expect(find.textContaining('找不到符合的卡片'), findsOneWidget);
    expect(store.cards, isEmpty);
    expect(store.bookmarks, isEmpty);
  });

  testWidgets('從相關卡片刪除範例後回到卡片匣，重開後仍保留刪除結果', (tester) async {
    final store = MemoryStore();
    await launch(tester, store: store);
    await tap(tester, find.text('把散步留在行事曆裡'));
    await tap(tester, find.text('早晨的小小儀式'));
    await tap(tester, find.text('把散步留在行事曆裡'));
    await chooseCardAction(tester, '刪除卡片');
    await tap(tester, find.text('刪除卡片'));
    expect(find.text('3 張卡片'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await launch(tester, store: store, locale: const Locale('en'));
    expect(find.text('3 cards'), findsOneWidget);
    expect(find.text('Put a walk on the calendar'), findsNothing);
    for (final title in [
      'Good ideas need a little space',
      'Give the next meeting three minutes',
      'A small morning ritual',
    ]) {
      await tap(tester, find.text(title));
      await chooseCardAction(tester, 'Delete card');
      await tap(tester, find.text('Delete card'));
    }
    expect(find.text('0 cards'), findsOneWidget);
    expect(find.textContaining('Your card box is empty'), findsOneWidget);
  });

  testWidgets('封存失敗可重試，封存卡只在已封存清單顯示，還原後保留收藏', (tester) async {
    final store = MemoryStore();
    await launch(tester, store: store);
    const title = '好點子需要一點空白';
    await tap(tester, find.text(title));
    store.failUpdate = true;
    await chooseCardAction(tester, '封存卡片');
    expect(find.text('未能儲存變更，請再試一次。'), findsOneWidget);
    store.failUpdate = false;
    await chooseCardAction(tester, '封存卡片');
    expect(find.text('3 張卡片'), findsOneWidget);
    expect(find.text(title), findsNothing);
    await tap(tester, find.widgetWithText(ChoiceChip, '收藏'));
    expect(find.textContaining('還沒有收藏'), findsOneWidget);
    expect(find.text(title), findsNothing);
    await tap(tester, find.byTooltip('搜尋卡片'));
    await tester.enterText(find.byType(TextField), title);
    await tap(tester, find.widgetWithText(ChoiceChip, '全部'));
    expect(find.textContaining('找不到符合的卡片'), findsOneWidget);
    await tap(tester, find.widgetWithText(ChoiceChip, '已封存'));
    expect(find.text('1 張卡片'), findsOneWidget);
    // The search input also displays the title.
    await tap(tester, find.byTooltip('關閉搜尋'));
    await tap(tester, find.text(title));
    await chooseCardAction(tester, '取消封存');
    expect(find.text('目前沒有已封存的卡片。'), findsOneWidget);
    await tap(tester, find.widgetWithText(ChoiceChip, '收藏'));
    expect(find.text(title), findsOneWidget);
  });

  testWidgets('暫停修改後保留手稿，忽略前段遲來結果，接上續錄的最終辨識', (tester) async {
    var speech = '第一版';
    final store = MemoryStore();
    await launch(
      tester,
      store: store,
      recognition: (method) => speech,
      finalizingSpeech: true,
    );
    await tap(tester, find.text('開始錄音'));
    await tester.pump(const Duration(seconds: 2));
    await tap(tester, find.text('暫停'));
    await tester.enterText(find.byType(TextField), '我改過的第一段');
    speech = '前段延遲定稿';
    await tester.pump(const Duration(milliseconds: 360));
    expect(find.text('我改過的第一段'), findsOneWidget);
    await tap(tester, find.text('繼續'));
    speech += ' 第二';
    await tester.pump(const Duration(milliseconds: 360));
    expect(find.text('我改過的第一段 第二'), findsOneWidget);
    speech += '段';
    await tap(tester, find.text('暫停'));
    expect(find.text('我改過的第一段 第二段'), findsOneWidget);
    await tap(tester, find.text('繼續'));
    speech += ' 第三';
    await tap(tester, find.text('完成錄音'));
    speech += '段';
    await tap(tester, find.text('儲存卡片'));
    expect(store.cards.single.content.transcript, '我改過的第一段 第二段 第三段');
  });

  testWidgets('暫停清空逐字稿後直接儲存，最後辨識結果也不會把文字加回', (tester) async {
    final store = MemoryStore();
    await launch(
      tester,
      store: store,
      recognition: (method) => method == 'finish' ? '最終辨識' : '原文',
    );
    await tap(tester, find.text('開始錄音'));
    await tester.pump(const Duration(seconds: 2));
    await tap(tester, find.text('暫停'));
    await tester.enterText(find.byType(TextField), '');
    await tap(tester, find.text('完成錄音'));
    await tap(tester, find.text('儲存卡片'));
    expect(store.cards.single.content.transcript, isEmpty);
    expect(find.byTooltip('播放錄音'), findsOneWidget);
  });

  testWidgets('錄音能暫停、繼續、編輯並存回卡片匣', (tester) async {
    final calls = <String>[];
    await launch(tester, calls: calls);
    expect(find.text('想唸'), findsOneWidget);
    await tap(tester, find.text('開始錄音'));
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('在窗邊聽見旋律。'), findsOneWidget);
    await tap(tester, find.text('暫停'));
    final clock = tester
        .widget<Text>(find.textContaining(RegExp(r'^\d+:\d+$')))
        .data!;
    await tester.pump(const Duration(seconds: 8));
    expect(find.text(clock), findsOneWidget);
    await tap(tester, find.text('繼續'));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text(clock), findsNothing);
    await tap(tester, find.text('完成錄音'));
    await tester.enterText(find.byType(TextFormField).first, ' ');
    await tap(tester, find.text('儲存卡片'));
    expect(find.text('請填寫卡片標題。'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, '巷口的聲音');
    await tester.enterText(find.byType(TextFormField).last, '在窗邊聽見一段旋律。');
    await tap(tester, find.byTooltip('返回'));
    await tap(tester, find.text('完成錄音'));
    await tap(tester, find.text('儲存卡片'));
    expect(find.text('巷口的聲音'), findsOneWidget);
    expect(find.text('在窗邊聽見一段旋律。'), findsOneWidget);
    await tap(tester, find.byTooltip('播放錄音'));
    await tester.pump(const Duration(seconds: 1));
    await tap(tester, find.byTooltip('暫停播放'));
    expect(
      calls,
      containsAllInOrder([
        'start',
        'pause',
        'start',
        'pause',
        'finish',
        'play',
        'player',
        'stopPlayer',
      ]),
    );
    await chooseCardAction(tester, '加入收藏');
    await tap(tester, find.byTooltip('返回'));
    expect(find.text('5 張卡片'), findsOneWidget);
    await tap(tester, find.widgetWithText(ChoiceChip, '收藏'));
    expect(find.text('巷口的聲音'), findsOneWidget);
    await tap(tester, find.byTooltip('搜尋卡片'));
    await tester.enterText(find.byType(TextField), '旋律');
    await tester.pumpAndSettle();
    expect(find.text('巷口的聲音'), findsOneWidget);
    expect(find.text('好點子需要一點空白'), findsNothing);
    await tester.enterText(find.byType(TextField), '找不到這段文字');
    await tester.pumpAndSettle();
    expect(find.textContaining('找不到符合的卡片'), findsOneWidget);
  });

  testWidgets('繁中錄音使用裝置模型標籤，下載期間也可直接只錄音', (tester) async {
    final locales = <String?>[];
    await launch(tester, recordingLocales: locales);
    await tap(tester, find.text('開始錄音'));
    expect(locales, ['cmn-Hant-TW']);
    await tap(tester, find.byTooltip('返回'));
    await tap(tester, find.text('捨棄錄音'));
    await launch(
      tester,
      setup: Completer<String?>(),
      recordingLocales: locales,
    );
    await tap(tester, find.text('開始錄音'));
    expect(find.textContaining('可能需要下載模型'), findsOneWidget);
    expect(locales.length, 1);
    await tap(tester, find.text('先只錄音'));
    expect(locales, ['cmn-Hant-TW', null]);
    expect(find.text('錄音中'), findsOneWidget);
  });

  testWidgets('詳情可播放到結尾、重播及往返相關卡片', (tester) async {
    await launch(tester);
    await tap(tester, find.text('把散步留在行事曆裡'));
    await tap(tester, find.byTooltip('播放進度示範'));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('00:02 / 00:42'), findsOneWidget);
    await tap(tester, find.byTooltip('暫停播放示範'));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('00:02 / 00:42'), findsOneWidget);
    await tap(tester, find.byTooltip('播放進度示範'));
    await tester.pump(const Duration(seconds: 40));
    expect(find.text('00:42 / 00:42'), findsOneWidget);
    await tap(tester, find.byTooltip('播放進度示範'));
    expect(find.text('00:00 / 00:42'), findsOneWidget);
    await tap(tester, find.text('早晨的小小儀式'));
    await chooseCardAction(tester, '加入收藏');
    await tap(tester, find.byTooltip('返回'));
    expect(find.text('00:00 / 00:42'), findsOneWidget);
    await tap(tester, find.byTooltip('返回'));
    await tap(tester, find.widgetWithText(ChoiceChip, '收藏'));
    expect(find.text('早晨的小小儀式'), findsOneWidget);
    expect(find.text('把散步留在行事曆裡'), findsNothing);
  });

  testWidgets('平板橫式把操作與內容並排，旋轉保留搜尋、錄音與編輯內容', (tester) async {
    const portrait = Size(601, 1006);
    const landscape = Size(1006, 601);
    Future<void> rotate(Size size) async {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
    }

    await launch(tester, size: landscape);
    expect(
      tester.getTopRight(find.text('開始錄音')).dx,
      lessThan(tester.getTopLeft(find.text('我的卡片匣')).dx),
    );
    await tap(tester, find.byTooltip('搜尋卡片'));
    await tester.enterText(find.byType(TextField), '散步');
    await rotate(portrait);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '散步',
    );
    expect(find.text('好點子需要一點空白'), findsNothing);
    await tap(tester, find.byTooltip('關閉搜尋'));
    await tap(tester, find.text('開始錄音'));
    await tester.pump(const Duration(seconds: 7));
    await rotate(landscape);
    expect(
      tester.getTopRight(find.text('錄音室')).dx,
      lessThan(tester.getTopLeft(find.text('即時逐字稿')).dx),
    );
    expect(find.text('在窗邊聽見旋律。'), findsOneWidget);
    await tap(tester, find.text('完成錄音'));
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, '橫放的平板');
    await tester.enterText(fields.last, '旋轉後繼續編輯。');
    tester.view.viewInsets = const FakeViewPadding(bottom: 230);
    await tester.pumpAndSettle();
    expect(
      tester.getTopRight(fields.first).dx,
      lessThan(tester.getTopLeft(fields.last).dx),
    );
    await rotate(portrait);
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).last)
          .controller
          .text,
      '旋轉後繼續編輯。',
    );
    tester.view.resetViewInsets();
    await rotate(landscape);
    await tap(tester, find.text('儲存卡片'));
    expect(find.text('旋轉後繼續編輯。'), findsOneWidget);
    expect(
      tester.getTopRight(find.text('橫放的平板')).dx,
      lessThan(tester.getTopLeft(find.text('逐字稿')).dx),
    );
    await rotate(portrait);
    expect(
      tester.getBottomLeft(find.text('橫放的平板')).dy,
      lessThan(tester.getTopLeft(find.text('逐字稿')).dy),
    );
    await tap(tester, find.byTooltip('返回'));
    expect(find.text('5 張卡片'), findsOneWidget);
  });

  testWidgets('英文回退、複數與語言偏好會套用到範例卡片及收藏', (tester) async {
    await launch(
      tester,
      locale: const Locale('fr', 'FR'),
      size: const Size(1006, 601),
    );
    expect(find.text('My cards'), findsOneWidget);
    final strings = tester.element(find.text('My cards')).l10n;
    expect(
      [strings.cardCount(0), strings.cardCount(1), strings.cardCount(4)],
      ['0 cards', '1 card', '4 cards'],
    );
    await tap(tester, find.byTooltip('Search cards'));
    await tester.enterText(find.byType(TextField), 'Everyday life');
    await tester.pumpAndSettle();
    expect(find.text('Put a walk on the calendar'), findsOneWidget);
    expect(find.text('Good ideas need a little space'), findsNothing);
    await tap(tester, find.byTooltip('Close search'));
    await tap(tester, find.text('Put a walk on the calendar'));
    await chooseCardAction(tester, 'Add bookmark');
    expect(find.text('A small morning ritual'), findsOneWidget);
    tester.platformDispatcher.localesTestValue = [
      const Locale('fr'),
      const Locale('zh', 'TW'),
    ];
    await tester.pumpAndSettle();
    expect(find.text('把散步留在行事曆裡'), findsOneWidget);
    expect(find.text('早晨的小小儀式'), findsOneWidget);
    await expectBookmarked(tester);
    await tap(tester, find.byTooltip('返回'));
    await tap(tester, find.widgetWithText(ChoiceChip, '收藏'));
    expect(find.text('把散步留在行事曆裡'), findsOneWidget);
    expect(find.text('早晨的小小儀式'), findsNothing);
  });

  testWidgets('切換語言會更新驗證提示，保留辨識原文與使用者輸入', (tester) async {
    await launch(
      tester,
      locale: const Locale('en', 'GB'),
      recognized: 'I heard a piano.',
    );
    await tap(tester, find.text('Start recording'));
    await tester.pump(const Duration(seconds: 7));
    expect(find.text('I heard a piano.'), findsOneWidget);
    await tap(tester, find.text('Pause'));
    await tap(tester, find.text('Finish recording'));
    final fields = find.byType(TextFormField);
    expect(
      tester.widget<TextFormField>(fields.first).controller!.text,
      'I heard a piano.',
    );
    await tester.enterText(fields.first, '');
    await tap(tester, find.text('Save card'));
    expect(find.text('Enter a card title.'), findsOneWidget);
    tester.platformDispatcher.localesTestValue = [const Locale('zh', 'HK')];
    await tester.pumpAndSettle();
    expect(find.text('請填寫卡片標題。'), findsOneWidget);
    expect(
      tester.widget<TextFormField>(fields.first).controller!.text,
      isEmpty,
    );
    expect(
      tester.widget<TextFormField>(fields.last).controller!.text,
      'I heard a piano.',
    );
    await tester.enterText(fields.first, 'My 日記');
    await tester.enterText(fields.last, '第一段：Hello.');
    tester.platformDispatcher.localesTestValue = [const Locale('en')];
    await tester.pumpAndSettle();
    await tap(tester, find.text('Save card'));
    expect(find.text('My 日記'), findsOneWidget);
    expect(find.text('第一段：Hello.'), findsOneWidget);
    expect(find.text('Everyday life'), findsOneWidget);
    tester.platformDispatcher.localesTestValue = [const Locale('zh', 'TW')];
    await tester.pumpAndSettle();
    expect(find.text('My 日記'), findsOneWidget);
    expect(find.text('第一段：Hello.'), findsOneWidget);
    expect(find.text('生活'), findsOneWidget);
  });

  testWidgets('拒絕麥克風權限可返回，辨識離線時仍可單獨儲存錄音', (tester) async {
    final calls = <String>[];
    await launch(tester, micAllowed: false, calls: calls);
    await tap(tester, find.text('開始錄音'));
    expect(find.textContaining('麥克風權限'), findsOneWidget);
    expect(calls, isNot(contains('start')));
    await tap(tester, find.byTooltip('返回'));
    await launch(tester, recognized: '');
    await tap(tester, find.text('開始錄音'));
    await tester.pump(const Duration(seconds: 2));
    await tap(tester, find.text('完成錄音'));
    await tester.enterText(find.byType(TextFormField).first, '原音');
    await tap(tester, find.text('儲存卡片'));
    expect(find.text('這段錄音沒有逐字稿。'), findsOneWidget);
    expect(find.byTooltip('播放錄音'), findsOneWidget);
  });

  testWidgets('英文窄螢幕放大字級仍可操作錄音及返回對話框', (tester) async {
    await launch(
      tester,
      locale: const Locale('en'),
      size: const Size(320, 568),
      scale: 2,
    );
    await tap(tester, find.text('Start recording'));
    await tap(tester, find.text('Pause'));
    expect(find.text('Resume'), findsOneWidget);
    await tap(tester, find.byTooltip('Back'));
    expect(find.text('Leave this recording?'), findsOneWidget);
    await tap(tester, find.text('Discard recording'));
    expect(find.text('4 cards'), findsOneWidget);
  });

  testWidgets('窄螢幕與兩倍字級可操作，系統返回會詢問是否捨棄', (tester) async {
    await launch(tester, size: const Size(320, 568), scale: 2);
    await tap(tester, find.text('開始錄音'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, find.text('保留錄音'));
    expect(find.text('錄音室'), findsOneWidget);
    await tap(tester, find.text('完成錄音'));
    await tap(tester, find.byTooltip('返回'));
    await tap(tester, find.byTooltip('返回'));
    await tap(tester, find.text('捨棄錄音'));
    expect(find.text('4 張卡片'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
