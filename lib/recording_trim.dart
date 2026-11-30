import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'recording_pcm.dart';
import 'transcript_timing.dart';

typedef PreparedRecording = ({int milliseconds, List<SpeechCue> cues});

Future<PreparedRecording> finishRecording(
  String path,
  int milliseconds,
  String text,
  List<SpeechCue> cues, {
  required bool complete,
}) async {
  if (cues.any(
    (cue) => cue.startMs >= milliseconds || (cue.endMs ?? 0) > milliseconds + 1,
  )) {
    return (milliseconds: milliseconds, cues: const <SpeechCue>[]);
  }
  if (!complete || text.trim().isEmpty) {
    return (milliseconds: milliseconds, cues: cues);
  }
  return Isolate.run(() => _prepareRecording(path, milliseconds, text, cues));
}

/// Run on a worker isolate after the native writer has closed the draft.
PreparedRecording _prepareRecording(
  String path,
  int capturedMs,
  String text,
  List<SpeechCue> cues,
) {
  final original = (milliseconds: capturedMs, cues: cues);

  final file = File(path);
  final staging = File('$path.trim');
  try {
    final input = file.openSync();
    late final PreparedRecording result;
    try {
      final pcm = path.endsWith('.caf')
          ? RecordingPcm.readCaf(input)
          : RecordingPcm.readWav(input);
      final frames = pcm.size ~/ pcm.stride;
      final duration = (frames * 1000 / pcm.rate).ceil();
      if ((duration - capturedMs).abs() > 2 ||
          cues.any((c) => c.startMs >= duration || (c.endMs ?? 0) > duration)) {
        return (milliseconds: capturedMs, cues: const <SpeechCue>[]);
      }
      // Audible material can precede or outlast recognized words. Keep it too.
      final first = _soundEdge(input, pcm, fromEnd: false);
      if (first == null) return original;
      final end = _soundEdge(input, pcm, fromEnd: true)! + 1;
      final firstMs = first * 1000 ~/ pcm.rate;
      final endMs = (end * 1000 / pcm.rate).ceil();
      if (cues.isEmpty && endMs - firstMs < 100) return original;
      if (cues.isNotEmpty &&
          cues.last.endMs == null &&
          endMs <= cues.last.startMs) {
        // A start-only result cannot establish where a very quiet last word ends.
        return original;
      }
      final timed = cues.isEmpty
          ? [SpeechCue(text, firstMs, endMs, estimated: true)]
          : cues;
      final speechStart = math.min(firstMs, timed.first.startMs);
      final speechEnd = timed.fold(
        endMs,
        (v, c) => math.max(v, c.endMs ?? c.startMs),
      );
      final startMs = math.max(0, speechStart - 500);
      final from = startMs * pcm.rate ~/ 1000;
      final to = math.min(frames, ((speechEnd + 500) * pcm.rate / 1000).ceil());
      if (from == 0 && to == frames) {
        return (milliseconds: duration, cues: timed);
      }
      final output = staging.openSync(mode: FileMode.write);
      try {
        _copy(input, output, 0, pcm.offset);
        final kept = (to - from) * pcm.stride;
        final sizeField = ByteData(pcm.caf ? 8 : 4);
        if (pcm.caf) {
          sizeField.setInt64(0, kept + 4);
          output.setPositionSync(pcm.offset - 12);
        } else {
          sizeField.setUint32(0, kept + 36, Endian.little);
          output.setPositionSync(4);
          output.writeFromSync(sizeField.buffer.asUint8List());
          sizeField.setUint32(0, kept, Endian.little);
          output.setPositionSync(40);
        }
        output.writeFromSync(sizeField.buffer.asUint8List());
        output.setPositionSync(pcm.offset);
        _copy(input, output, pcm.offset + from * pcm.stride, kept);
        final suffix = pcm.offset + pcm.size;
        _copy(input, output, suffix, input.lengthSync() - suffix);
        output.flushSync();
      } finally {
        output.closeSync();
      }
      result = (
        milliseconds: ((to - from) * 1000 / pcm.rate).ceil(),
        cues: [for (final cue in timed) cue.shifted(startMs)],
      );
    } finally {
      input.closeSync();
    }
    staging.renameSync(path);
    return result;
  } on IOException {
    return original;
  } on FormatException {
    return original;
  } finally {
    try {
      if (staging.existsSync()) staging.deleteSync();
    } on FileSystemException {
      // The draft directory is cleaned after saving or discarding.
    }
  }
}

int? _soundEdge(
  RandomAccessFile input,
  RecordingPcm pcm, {
  required bool fromEnd,
}) {
  final frames = pcm.size ~/ pcm.stride;
  var remaining = frames;
  while (remaining > 0) {
    final count = math.min(remaining, 8192);
    final start = fromEnd ? remaining - count : frames - remaining;
    input.setPositionSync(pcm.offset + start * pcm.stride);
    final data = input.readSync(count * pcm.stride);
    if (data.length != count * pcm.stride) {
      throw const FormatException('Short audio');
    }
    final b = ByteData.sublistView(data);
    for (var i = 0; i < count; i++) {
      final frame = fromEnd ? count - 1 - i : i;
      for (var c = 0; c < pcm.channels; c++) {
        // A conservative peak threshold (~-51 dBFS) also retains quiet sounds.
        if (pcm.sample16(b, frame * pcm.stride + c * pcm.width).abs() >= 96) {
          return start + frame;
        }
      }
    }
    remaining -= count;
  }
  return null;
}

void _copy(
  RandomAccessFile input,
  RandomAccessFile output,
  int offset,
  int count,
) {
  input.setPositionSync(offset);
  while (count > 0) {
    final data = input.readSync(math.min(count, 256 * 1024));
    if (data.isEmpty) throw const FormatException('Short audio');
    output.writeFromSync(data);
    count -= data.length;
  }
}
