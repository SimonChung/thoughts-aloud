import 'dart:convert';
import 'dart:io';

import 'cards.dart';
import 'transcript_timing.dart';
import 'voice_media.dart';
import 'sync/card_revision.dart' show FieldVersions;

typedef LibraryContents = ({
  List<RecordedCard> cards,
  Map<String, bool> bookmarks,
  Set<String> archived,
  Set<String> deletedSamples,
  Map<String, CardTextChanges> sampleEdits,
});

class CardStore {
  CardStore({Directory? directory}) : _root = directory;
  Directory? _root;

  Future<Directory> get root async => _root ??= Directory(
    (await voiceChannel.invokeMethod<String>('library'))!,
  );

  Future<LibraryContents> load() async {
    final directory = await root;
    final cards = <RecordedCard>[];
    final bookmarks = <String, bool>{};
    final deletedSamples = <String>{};
    final sampleEdits = <String, CardTextChanges>{};
    final edits = Directory('${directory.path}/sample-edits');
    final deleted = Directory('${directory.path}/deleted');
    final marks = Directory('${directory.path}/bookmarks');
    // Older libraries already ignore subdirectories in bookmarks.
    final archives = Directory('${marks.path}/archived');
    final archived = <String>{};
    if (await deleted.exists()) {
      await for (final entry in deleted.list(followLinks: false)) {
        final id = entry.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (entry is File) deletedSamples.add(id);
        await _cleanDeleted(
          entry,
          File('${marks.path}/$id'),
          File('${edits.path}/$id'),
          File('${archives.path}/$id'),
        );
      }
    }
    await for (final entry in directory.list(followLinks: false)) {
      final id = entry.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (entry is Directory &&
          id != 'bookmarks' &&
          id != '.drive' &&
          id != 'deleted' &&
          id != 'sample-edits') {
        final json = jsonDecode(
          await File('${entry.path}/card.json').readAsString(),
        );
        cards.add(
          RecordedCard(
            id,
            (title: json['title'], transcript: json['transcript']),
            DateTime.parse(json['createdAt']).toLocal(),
            json['seconds'],
            '${entry.path}/${json['audio']}',
            SpeechCue.read(json['cues']),
          ),
        );
      }
    }
    if (await edits.exists()) {
      await for (final entry in edits.list(followLinks: false)) {
        if (entry is! File) continue;
        final id = entry.uri.pathSegments.last;
        if (deletedSamples.contains(id)) continue;
        final json = jsonDecode(await entry.readAsString());
        sampleEdits[id] = (
          title: json['title'],
          transcript: json['transcript'],
        );
      }
    }
    if (await marks.exists()) {
      await for (final entry in marks.list(followLinks: false)) {
        if (entry is File && !entry.path.endsWith('.tmp')) {
          bookmarks[entry.uri.pathSegments.last] =
              await entry.readAsString() == '1';
        }
      }
    }
    if (await archives.exists()) {
      await for (final entry in archives.list(followLinks: false)) {
        if (entry is File) archived.add(entry.uri.pathSegments.last);
      }
    }
    cards.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return (
      cards: cards,
      bookmarks: bookmarks,
      archived: archived,
      deletedSamples: deletedSamples,
      sampleEdits: sampleEdits,
    );
  }

  Future<void> delete(VoiceCard card) async {
    final directory = await root;
    final deleted = await Directory('${directory.path}/deleted').create();
    final path = '${deleted.path}/${card.id}';
    // Renaming commits the removal before any audio or metadata is unlinked.
    // A marker file keeps a bundled sample hidden across launches.
    final entry = card is RecordedCard
        ? await Directory('${directory.path}/${card.id}').rename(path)
        : await File(path).create();
    await _cleanDeleted(
      entry,
      File('${directory.path}/bookmarks/${card.id}'),
      File('${directory.path}/sample-edits/${card.id}'),
      File('${directory.path}/bookmarks/archived/${card.id}'),
    );
  }

  Future<void> _cleanDeleted(
    FileSystemEntity entry,
    File bookmark,
    File sampleEdit,
    File archive,
  ) async {
    try {
      if (await bookmark.exists()) await bookmark.delete();
      if (await archive.exists()) await archive.delete();
      if (entry is File && await sampleEdit.exists()) await sampleEdit.delete();
      if (entry is Directory) await entry.delete(recursive: true);
    } on FileSystemException {
      // The card is already out of the library. Retry cleanup on next load.
    }
  }

  Future<RecordedCard> save(
    VoiceDraft draft,
    CardText content,
    DateTime date,
    int seconds,
  ) async {
    final destination = Directory('${(await root).path}/${draft.id}');
    final audio = File(draft.path);
    if (await audio.length() == 0) {
      throw const FormatException('Empty recording');
    }
    final name = audio.uri.pathSegments.last;
    await File('${audio.parent.path}/card.json').writeAsString(
      jsonEncode({
        'title': content.title,
        'transcript': content.transcript,
        'createdAt': date.toUtc().toIso8601String(),
        'seconds': seconds,
        'audio': name,
        if (draft.cues.isNotEmpty)
          'cues': draft.cues.map((c) => c.toJson()).toList(),
      }),
      flush: true,
    );
    // Both directories live in the app sandbox on the same filesystem. The
    // library sees audio and metadata together only once the rename succeeds.
    await audio.parent.rename(destination.path);
    return RecordedCard(
      draft.id,
      content,
      date,
      seconds,
      '${destination.path}/$name',
      draft.cues,
    );
  }

  Future<void> updateText(VoiceCard card) async {
    final directory = await root;
    switch (card) {
      case RecordedCard():
        final file = File('${directory.path}/${card.id}/card.json');
        final metadata =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        metadata['title'] = card.content.title;
        metadata['transcript'] = card.content.transcript;
        await _replaceFile(file, jsonEncode(metadata));
      case SampleCard():
        final dir = await Directory('${directory.path}/sample-edits').create();
        await _replaceFile(
          File('${dir.path}/${card.id}'),
          jsonEncode({
            'title': card.edits.title,
            'transcript': card.edits.transcript,
          }),
        );
    }
  }

  FieldVersions? editVersions(String id) => null;

  Future<void> edit(
    VoiceCard card,
    CardTextChanges changes, {
    FieldVersions? base,
  }) => updateText(card.withChanges(changes));

  Future<void> bookmark(String id, bool saved) async {
    final dir = await Directory('${(await root).path}/bookmarks')
        .create(recursive: true);
    await _replaceFile(File('${dir.path}/$id'), saved ? '1' : '0');
  }

  Future<void> setArchived(String id, bool archived) async {
    final marker = File('${(await root).path}/bookmarks/archived/$id');
    if (archived) {
      await marker.create(recursive: true);
    } else {
      try {
        await marker.delete();
      } on PathNotFoundException {
        // Already unarchived.
      }
    }
  }

  Future<void> _replaceFile(File file, String contents) async {
    final staging = await file.parent.createTemp('.write-');
    try {
      final tmp = await File('${staging.path}/value')
          .writeAsString(contents, flush: true);
      await tmp.rename(file.path);
    } finally {
      try {
        await staging.delete(recursive: true);
      } on FileSystemException {
        // Readers ignore staging directories after a committed write.
      }
    }
  }
}
