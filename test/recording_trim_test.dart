import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:thoughts_aloud/card_store.dart';
import 'package:thoughts_aloud/recording_trim.dart';
import 'package:thoughts_aloud/sync/caf_playback.dart';
import 'package:thoughts_aloud/transcript_timing.dart';
import 'package:thoughts_aloud/voice_media.dart';

const rate = 16000;
Uint8List recording({
  required bool caf,
  required bool Function(int ms) voiced,
  int durationMs = 4000,
}) {
  final frames = durationMs * rate ~/ 1000;
  final stride = caf ? 8 : 2; // Float stereo or integer mono.
  final header = caf ? 68 : 44;
  final size = frames * stride;
  final bytes = Uint8List(header + size), b = ByteData.sublistView(bytes);
  void tag(int at, String s) => bytes.setAll(at, ascii.encode(s));
  const le = Endian.little;
  if (caf) {
    tag(0, 'caff');
    b.setUint16(4, 1);
    tag(8, 'desc');
    b.setInt64(12, 32);
    b.setFloat64(20, rate.toDouble());
    tag(28, 'lpcm');
    b.setUint32(32, 3);
    b.setUint32(36, stride);
    b.setUint32(40, 1);
    b.setUint32(44, 2);
    b.setUint32(48, 32);
    tag(52, 'data');
    b.setInt64(56, -1);
  } else {
    tag(0, 'RIFF');
    b.setUint32(4, size + 36, le);
    tag(8, 'WAVEfmt ');
    b.setUint32(16, 16, le);
    b.setUint16(20, 1, le);
    b.setUint16(22, 1, le);
    b.setUint32(24, rate, le);
    b.setUint32(28, rate * stride, le);
    b.setUint16(32, stride, le);
    b.setUint16(34, 16, le);
    tag(36, 'data');
    b.setUint32(40, size, le);
  }
  for (var i = 0; i < frames; i++) {
    if (!voiced(i * 1000 ~/ rate)) continue;
    if (caf) {
      b.setFloat32(header + i * stride + 4, 0.2, le);
    } else {
      b.setInt16(header + i * stride, 6000, le);
    }
  }
  return bytes;
}

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('trim_'));
  tearDown(() => dir.delete(recursive: true));
  for (final caf in [false, true]) {
    test(
      'keeps both 500 ms margins and internal pause in ${caf ? "CAF" : "WAV"}',
      () async {
        final bytes = recording(
          caf: caf,
          voiced: (ms) =>
              (ms >= 1000 && ms < 1500) || (ms >= 2200 && ms < 3000),
        );
        final file = await File('${dir.path}/voice.${caf ? "caf" : "wav"}')
            .writeAsBytes(bytes);
        final result = await finishRecording(file.path, 4000, 'one two', const [
          SpeechCue('one', 1100, 1400),
          SpeechCue('two', 2200, null),
        ], complete: true);
        expect(result.milliseconds, 3000);
        expect(result.cues.first.toJson(), {
          'text': 'one',
          'startMs': 600,
          'endMs': 900,
        });
        expect(result.cues.last.startMs, 1700);
        final output = await file.readAsBytes();
        final header = caf ? 68 : 44, stride = caf ? 8 : 2;
        expect(
          output.sublist(header),
          bytes.sublist(header + 8000 * stride, header + 56000 * stride),
        );
        final info = ByteData.sublistView(output);
        if (caf) {
          expect(info.getInt64(56), output.length - 64);
          expect(await File(await playableCaf(file)).length(), 44 + 48000 * 4);
        } else {
          expect(info.getUint32(4, Endian.little), output.length - 8);
          expect(info.getUint32(40, Endian.little), output.length - 44);
        }
      },
    );
  }
  for (final haveWordTimes in [true, false]) {
    test(
      'ignores a start tap and room tone and rebases saved timestamps (words: $haveWordTimes)',
      () async {
        const firstMs = 1400, endMs = 2800;
        final bytes = recording(
          caf: false,
          voiced: (ms) => ms >= firstMs && ms < endMs,
        );
        final pcm = ByteData.sublistView(bytes);
        for (var frame = 0; frame < firstMs * rate ~/ 1000; frame++) {
          final hum =
              ((frame < rate ~/ 8 ? 0 : 360) *
                      math.sin(2 * math.pi * 120 * frame / rate))
                  .round();
          final click = frame >= 500 && frame < 540 ? 7000 : 0;
          pcm.setInt16(44 + frame * 2, hum + click, Endian.little);
        }
        final file = await File('${dir.path}/voice.wav').writeAsBytes(bytes);
        final r = await finishRecording(
          file.path,
          4000,
          'one two',
          haveWordTimes
              ? const [
                  SpeechCue('one', firstMs, 1700),
                  SpeechCue('two', 2100, endMs),
                ]
              : [],
          complete: true,
        );
        expect(r.milliseconds, 2400);
        expect(r.cues.first.startMs, 500);
        if (haveWordTimes) {
          expect(r.cues.first.endMs, 800);
          expect(r.cues.last.startMs, 1200);
        } else {
          expect(r.cues.single.estimated, isTrue);
        }
        expect(r.cues.last.endMs, 1900);
        final saved = await file.readAsBytes();
        expect(saved.sublist(44), bytes.sublist(44 + 900 * 32, 44 + 3300 * 32));
      },
    );
  }

  test(
    'a zero Android start marker does not pin a demonstrably silent prefix',
    () async {
      final file = await File('${dir.path}/voice.wav').writeAsBytes(
        recording(caf: false, voiced: (ms) => ms >= 1400 && ms < 2800),
      );
      final r = await finishRecording(file.path, 4000, 'one two', const [
        SpeechCue('one', 0, null),
        SpeechCue('two', 2100, null),
      ], complete: true);
      expect(r.milliseconds, 2400);
      expect(r.cues.first.startMs, 500);
      expect(r.cues.first.estimated, isTrue);
      expect(r.cues.last.startMs, 1200);
      expect(r.cues.last.endMs, isNull);
      expect(r.cues.last.estimated, isFalse);
    },
  );

  test('an early sound and a phrase timestamp in silence do not pin the tablet recording', () async {
    // Synthetic reconstruction of the timing observed on the Redmi. The
    // actual recording stays private.
    final bytes = recording(
      caf: false,
      durationMs: 13684,
      voiced: (ms) =>
          (ms >= 500 && ms < 780) ||
          (ms >= 9050 && ms < 9080) ||
          (ms >= 11580 && ms < 13160),
    );
    final f = await File('${dir.path}/voice.wav').writeAsBytes(bytes);
    final result = await finishRecording(f.path, 13684, 'phrase', const [
      SpeechCue('phrase', 9700, null),
    ], complete: true);
    expect(result.milliseconds, 2580);
    expect(result.cues.single.toJson(), {
      'text': 'phrase',
      'startMs': 500,
      'estimated': true,
    });
    expect(
      (await f.readAsBytes()).sublist(44),
      bytes.sublist(44 + 11080 * 32, 44 + 13660 * 32),
    );
  });

  test(
    'keeps sustained early speech even when the first timestamp is late',
    () async {
      final bytes = recording(
        caf: false,
        voiced: (ms) =>
            (ms >= 200 && ms < 480) ||
            (ms >= 600 && ms < 950) ||
            (ms >= 2800 && ms < 3600),
      );
      final f = await File('${dir.path}/voice.wav').writeAsBytes(bytes);
      final result = await finishRecording(f.path, 4000, 'phrase', const [
        SpeechCue('phrase', 2800, null),
      ], complete: true);
      expect(result.cues.single.startMs, 2800);
      expect(result.cues.single.estimated, isFalse);
      expect(await f.readAsBytes(), bytes);
    },
  );

  test(
    'preserves a soft first word at its reported start after an isolated noise',
    () async {
      final bytes = recording(
        caf: false,
        voiced: (ms) => (ms >= 100 && ms < 300) || (ms >= 2800 && ms < 3400),
      );
      final samples = ByteData.sublistView(bytes);
      for (var frame = rate * 14 ~/ 10; frame < rate * 16 ~/ 10; frame++) {
        samples.setInt16(44 + 2 * frame, 54, Endian.little);
      }
      final f = await File('${dir.path}/voice.wav').writeAsBytes(bytes);
      final result = await finishRecording(f.path, 4000, 'phrase', const [
        SpeechCue('phrase', 1400, null),
      ], complete: true);
      expect(result.cues.single.startMs, 500);
      expect(result.cues.single.estimated, isFalse);
      expect(
        (await f.readAsBytes()).sublist(44),
        bytes.sublist(44 + 900 * 32, 44 + 3900 * 32),
      );
    },
  );

  test('keeps an early word with a known end even if louder speech comes much later', () async {
    final bytes = recording(
      caf: false,
      voiced: (ms) => ms >= 1400 && ms < 2800,
    );
    final f = await File('${dir.path}/voice.wav').writeAsBytes(bytes);
    final r = await finishRecording(f.path, 4000, 'quiet then loud', const [
      SpeechCue('quiet', 0, 120),
      SpeechCue('loud', 1400, 2800),
    ], complete: true);
    expect(r.milliseconds, 3300);
    expect(r.cues.first.startMs, 0);
    expect(r.cues.last.startMs, 1400);
  });

  test(
    'an isolated click without sustained voice is insufficient for trimming',
    () async {
      final bytes = recording(caf: false, voiced: (ms) => ms >= 20 && ms < 26);
      final f = await File('${dir.path}/voice.wav').writeAsBytes(bytes);
      final r = await finishRecording(
        f.path,
        4000,
        'uncertain',
        [],
        complete: true,
      );
      expect(r.milliseconds, 4000);
      expect(r.cues, isEmpty);
      expect(await f.readAsBytes(), bytes);
    },
  );

  test(
    'short leading silence is kept to the file boundary without padding',
    () async {
      final f = await File('${dir.path}/voice.wav').writeAsBytes(
        recording(caf: false, voiced: (ms) => ms >= 120 && ms < 800),
      );
      final r = await finishRecording(f.path, 4000, 'yes', const [
        SpeechCue('yes', 120, 800),
      ], complete: true);
      expect(r.milliseconds, 1300);
      expect(r.cues.single.startMs, 120);
    },
  );

  test(
    'timed quiet words expand the retained range to the original edges',
    () async {
      final bytes = recording(
        caf: false,
        voiced: (ms) => ms >= 1100 && ms < 2500,
      );
      final f = await File('${dir.path}/voice.wav').writeAsBytes(bytes);
      final r = await finishRecording(f.path, 4000, 'quiet', const [
        SpeechCue('quiet', 100, 3900),
      ], complete: true);
      expect(r.milliseconds, 4000);
      expect(await f.readAsBytes(), bytes);
    },
  );
  test(
    'complete text without word times gets a single audio-aligned phrase',
    () async {
      final f = await File('${dir.path}/voice.wav').writeAsBytes(
        recording(caf: false, voiced: (ms) => ms >= 1300 && ms < 2600),
      );
      final r = await finishRecording(
        f.path,
        4000,
        'a phrase',
        [],
        complete: true,
      );
      expect(r.milliseconds, 2300);
      expect(r.cues.single.toJson(), {
        'text': 'a phrase',
        'estimated': true,
        'startMs': 500,
        'endMs': 1800,
      });
    },
  );
  test('silence, missing text, incomplete recognition and bad timing preserve all bytes', () async {
    for (final (text, complete, silent, cues)
        in <(String, bool, bool, List<SpeechCue>)>[
          ('', true, false, []),
          ('text', true, true, []),
          ('partial', false, false, []),
          ('text', true, false, [const SpeechCue('bad', 7000, null)]),
          (
            'text',
            true,
            false,
            [const SpeechCue('quiet last word', 3500, null)],
          ),
        ]) {
      final bytes = recording(
        caf: false,
        voiced: (ms) => !silent && ms >= 1000 && ms < 2000,
      );
      final file = await File('${dir.path}/voice.wav').writeAsBytes(bytes);
      final r = await finishRecording(
        file.path,
        4000,
        text,
        cues,
        complete: complete,
      );
      expect(r.milliseconds, 4000);
      expect(await file.readAsBytes(), bytes);
    }
  });
  test(
    'reload and editing keep timestamps on the original spoken words',
    () async {
      final local = await Directory('${dir.path}/cards').create();
      final draft = await Directory('${dir.path}/draft').create();
      final audio = await File('${draft.path}/voice.wav')
          .writeAsBytes([1, 2, 3]);
      final store = CardStore(directory: local);
      final card = await store.save(
        VoiceDraft('id', audio.path, const [SpeechCue('spoken', 500, 900)]),
        (title: 'title', transcript: 'spoken'),
        DateTime.utc(2026),
        2,
      );
      await store.edit(card, (title: null, transcript: 'edited'));
      final loaded = (await store.load()).cards.single;
      expect(loaded.content.transcript, 'edited');
      expect(loaded.cues.single.toJson(), card.cues.single.toJson());
    },
  );
}
