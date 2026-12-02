import 'package:flutter/foundation.dart';

import 'card_store.dart';
import 'transcript_timing.dart';
import 'voice_media.dart';
import 'sync/card_revision.dart' show FieldVersions;
import 'l10n/generated/app_localizations.dart';

enum Cover { sunset, ripple, steps, blush }

enum LibraryFilter { all, saved, archived }

enum Topic {
  life,
  ideas,
  work;

  String label(AppLocalizations strings) => switch (this) {
    life => strings.topicLife,
    ideas => strings.topicIdeas,
    work => strings.topicWork,
  };
}

typedef CardText = ({String title, String transcript});
typedef CardTextChanges = ({String? title, String? transcript});

sealed class VoiceCard {
  const VoiceCard(
    this.id,
    this.createdAt,
    this.seconds,
    this.topic,
    this.cover,
  );
  final String id;
  final DateTime createdAt;
  final int seconds;
  final Topic topic;
  final Cover cover;

  CardText text(AppLocalizations strings);
  VoiceCard withChanges(CardTextChanges changes);
}

class RecordedCard extends VoiceCard {
  const RecordedCard(
    String id,
    this.content,
    DateTime createdAt,
    int seconds,
    this.audioPath, [
    this.cues = const [],
  ]) : super(id, createdAt, seconds, Topic.life, Cover.ripple);

  final String audioPath;
  final List<SpeechCue> cues;
  final CardText content;

  @override
  CardText text(AppLocalizations strings) => content;

  @override
  RecordedCard withChanges(CardTextChanges changes) => RecordedCard(
    id,
    (
      title: changes.title ?? content.title,
      transcript: changes.transcript ?? content.transcript,
    ),
    createdAt,
    seconds,
    audioPath,
    cues,
  );
}

class SampleCard extends VoiceCard {
  const SampleCard(
    super.id,
    this.translation,
    super.createdAt,
    super.seconds,
    super.topic,
    super.cover, {
    this.edits = (title: null, transcript: null),
  });
  final CardText Function(AppLocalizations) translation;
  final CardTextChanges edits;

  @override
  CardText text(AppLocalizations strings) {
    final original = translation(strings);
    return (
      title: edits.title ?? original.title,
      transcript: edits.transcript ?? original.transcript,
    );
  }

  @override
  SampleCard withChanges(CardTextChanges changes) => SampleCard(
    id,
    translation,
    createdAt,
    seconds,
    topic,
    cover,
    edits: (
      title: changes.title ?? edits.title,
      transcript: changes.transcript ?? edits.transcript,
    ),
  );
}

class CardLibrary extends ChangeNotifier {
  static final _samples = <SampleCard>[
    SampleCard(
      'sample-walk',
      (s) => (title: s.walkTitle, transcript: s.walkText),
      DateTime(2026, 11, 26, 9, 12),
      42,
      Topic.life,
      Cover.sunset,
    ),
    SampleCard(
      'sample-ideas',
      (s) => (title: s.ideasTitle, transcript: s.ideasText),
      DateTime(2026, 11, 25, 17, 35),
      68,
      Topic.ideas,
      Cover.ripple,
    ),
    SampleCard(
      'sample-meeting',
      (s) => (title: s.meetingTitle, transcript: s.meetingText),
      DateTime(2026, 11, 24, 13, 40),
      36,
      Topic.work,
      Cover.steps,
    ),
    SampleCard(
      'sample-morning',
      (s) => (title: s.morningTitle, transcript: s.morningText),
      DateTime(2026, 11, 23, 7, 48),
      54,
      Topic.life,
      Cover.blush,
    ),
  ];
  final _cards = <VoiceCard>[];
  final CardStore store;
  final _bookmarks = <String>{'sample-ideas'};
  final _archived = <String>{};
  final _saving = <String>{};

  CardLibrary(this.store);

  bool _disposed = false;
  int _loadVersion = 0;
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  Future<void> load() async {
    final version = ++_loadVersion;
    final data = await store.load();
    if (_disposed || version != _loadVersion) return;
    _cards
      ..clear()
      ..addAll(data.cards)
      ..addAll([
        for (final card in _samples)
          if (!data.deletedSamples.contains(card.id))
            card.withChanges(data.sampleEdits[card.id] ?? card.edits),
      ]);
    _bookmarks.clear();
    _bookmarks.add('sample-ideas');
    for (final entry in data.bookmarks.entries) {
      if (entry.value) {
        _bookmarks.add(entry.key);
      } else {
        _bookmarks.remove(entry.key);
      }
    }
    _bookmarks.removeAll(data.deletedSamples);
    _archived
      ..clear()
      ..addAll(data.archived);
    notifyListeners();
  }

  int count({required bool archived}) =>
      _cards.where((card) => isArchived(card) == archived).length;
  VoiceCard? cardById(String id) =>
      _cards.where((card) => card.id == id).firstOrNull;
  bool isSaved(VoiceCard card) => _bookmarks.contains(card.id);
  bool isArchived(VoiceCard card) => _archived.contains(card.id);
  bool saving(VoiceCard card) => _saving.contains(card.id);

  Iterable<VoiceCard> search(
    String query,
    AppLocalizations strings, {
    LibraryFilter filter = LibraryFilter.all,
  }) {
    final key = query.trim().toLowerCase();
    return _cards.where((card) {
      if (isArchived(card) != (filter == LibraryFilter.archived)) return false;
      if (filter == LibraryFilter.saved && !isSaved(card)) return false;
      if (key.isEmpty) return true;
      final text = card.text(strings);
      return [
        text.title,
        text.transcript,
        card.topic.label(strings),
      ].any((value) => value.toLowerCase().contains(key));
    });
  }

  Iterable<VoiceCard> related(VoiceCard card) => _cards
      .where(
        (other) =>
            other.id != card.id &&
            other.topic == card.topic &&
            !isArchived(other),
      )
      .take(2);

  Future<void> toggleBookmark(VoiceCard card) async {
    if (cardById(card.id) == null || !_saving.add(card.id)) return;
    final saved = !isSaved(card);
    notifyListeners();
    try {
      await store.bookmark(card.id, saved);
      if (saved) {
        _bookmarks.add(card.id);
      } else {
        _bookmarks.remove(card.id);
      }
    } finally {
      _saving.remove(card.id);
      notifyListeners();
    }
  }

  Future<void> delete(VoiceCard card) async {
    if (!_saving.add(card.id)) throw StateError('Card update in progress');
    notifyListeners();
    try {
      await store.delete(card);
      _cards.removeWhere((other) => other.id == card.id);
      _bookmarks.remove(card.id);
      _archived.remove(card.id);
    } finally {
      _saving.remove(card.id);
      notifyListeners();
    }
  }

  Future<void> setArchived(VoiceCard card, bool archived) async {
    if (cardById(card.id) == null || !_saving.add(card.id)) {
      throw StateError('Card is unavailable');
    }
    notifyListeners();
    try {
      await store.setArchived(card.id, archived);
      await load();
    } finally {
      _saving.remove(card.id);
      notifyListeners();
    }
  }

  Future<void> updateText(
    VoiceCard card,
    CardTextChanges changes, {
    FieldVersions? base,
  }) async {
    if (cardById(card.id) == null || !_saving.add(card.id)) {
      throw StateError('Card is no longer available for editing');
    }
    notifyListeners();
    try {
      await store.edit(card, changes, base: base);
      await load();
    } finally {
      _saving.remove(card.id);
      notifyListeners();
    }
  }

  Future<RecordedCard> save(
    VoiceDraft draft,
    CardText content,
    int seconds,
  ) async {
    final card = await store.save(draft, content, DateTime.now(), seconds);
    _cards.removeWhere((existing) => existing.id == card.id);
    _cards.insert(0, card);
    notifyListeners();
    return card;
  }
}

String timecode(int seconds) =>
    '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
