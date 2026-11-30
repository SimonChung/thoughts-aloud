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
      final firstCue = cues.firstOrNull;
      final first = _speechOnsetFrame(
        input,
        pcm,
        startOnlyMs: firstCue?.endMs == null ? firstCue?.startMs : null,
      );
      if (first == null) return original;
      final last = _lastSoundFrame(input, pcm);
      if (last == null || last < first) return original;
      final end = last + 1;
      final firstMs = first * 1000 ~/ pcm.rate;
      final endMs = (end * 1000 / pcm.rate).ceil();
      if (cues.isEmpty && endMs - firstMs < 100) return original;
      if (cues.isNotEmpty &&
          cues.last.endMs == null &&
          endMs <= cues.last.startMs) {
        // A start-only result cannot establish where a very quiet last word ends.
        return original;
      }
      var timed = cues;
      if (cues.isEmpty) {
        timed = [SpeechCue(text, firstMs, endMs, estimated: true)];
      } else if (cues.first.endMs == null &&
          firstMs - cues.first.startMs > 500 &&
          (cues.length == 1 ||
              (cues.first.startMs == 0 && cues[1].startMs > firstMs + 50))) {
        // Android may place a whole phrase in the quiet lead-in, or give a
        // placeholder zero before real word starts. Mark the correction as estimated.
        timed = [
          SpeechCue(cues.first.text, firstMs, null, estimated: true),
          ...cues.skip(1),
        ];
      }
      final speechStartFrame = math.min(
        first,
        timed.first.startMs * pcm.rate ~/ 1000,
      );
      final speechEnd = timed.fold(
        endMs,
        (v, c) => math.max(v, c.endMs ?? c.startMs),
      );
      final from = math.max(0, speechStartFrame - (pcm.rate / 2).ceil());
      final removedMs = (from * 1000 / pcm.rate).round();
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
        cues: [for (final cue in timed) cue.shifted(removedMs)],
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

/// Use 10 ms RMS windows so a single handling click cannot become the first
/// word. Only a quiet, reasonably steady opening is used to estimate room tone.
int? _speechOnsetFrame(
  RandomAccessFile input,
  RecordingPcm pcm, {
  int? startOnlyMs,
}) {
  final window = math.max(1, (pcm.rate / 100).round());
  // Microphones may first deliver muted buffers as they open. Keep those
  // windows out of the noise-floor estimate, but scan them on the file timeline.
  final opening = _windowLevels(
    input,
    pcm,
    window,
  ).take(40).where((level) => level >= 16).toList()..sort();
  var threshold = 64.0;
  if (opening.length >= 8) {
    final low = opening[opening.length ~/ 4];
    final high = opening[opening.length * 3 ~/ 4];
    if (low < 640 && high <= low * 1.8 + 24) {
      threshold = math.max(threshold, low * 2.5);
    }
  }

  final anchor = (startOnlyMs ?? 0) * pcm.rate ~/ 1000;
  final margin = (pcm.rate / 2).ceil();
  var frame = 0, activeWindows = 0;
  int? firstCandidate, groupStart, previousEnd;
  for (final level in _windowLevels(input, pcm, window)) {
    // Near a reported start, keep softer sounds that could be a quiet first word.
    final nearCue = anchor > 0 && frame >= anchor - margin;
    if (level >= (nearCue ? threshold * 0.75 : threshold)) {
      activeWindows++;
      if (activeWindows >= 4) {
        final start = frame - 3 * window;
        final end = frame + window;
        firstCandidate ??= start;
        if (previousEnd == null || start - previousEnd > margin) {
          groupStart = start;
        }
        previousEnd = end;
        // Ignore a brief, isolated sound far before the first timed phrase.
        // Keep earlier sustained speech, including syllables separated by short pauses.
        if (end >= anchor - margin || end - groupStart! >= margin) {
          return groupStart;
        }
      }
    } else {
      activeWindows = 0;
    }
    frame += window;
  }
  return firstCandidate;
}

Iterable<double> _windowLevels(
  RandomAccessFile input,
  RecordingPcm pcm,
  int window,
) sync* {
  input.setPositionSync(pcm.offset);
  var remaining = pcm.size ~/ pcm.stride;
  while (remaining > 0) {
    final frames = math.min(remaining, 64 * window);
    final bytes = input.readSync(frames * pcm.stride);
    if (bytes.length != frames * pcm.stride) {
      throw const FormatException('Short audio');
    }
    final data = ByteData.sublistView(bytes);
    for (var start = 0; start < frames; start += window) {
      final stop = math.min(start + window, frames);
      var power = 0.0;
      for (var i = start; i < stop; i++) {
        var peak = 0;
        for (var c = 0; c < pcm.channels; c++) {
          peak = math.max(
            peak,
            pcm.sample16(data, i * pcm.stride + c * pcm.width).abs(),
          );
        }
        power += peak * peak;
      }
      yield math.sqrt(power / (stop - start));
    }
    remaining -= frames;
  }
}

int? _lastSoundFrame(RandomAccessFile input, RecordingPcm pcm) {
  var remaining = pcm.size ~/ pcm.stride;
  while (remaining > 0) {
    final count = math.min(remaining, 8192);
    final start = remaining - count;
    input.setPositionSync(pcm.offset + start * pcm.stride);
    final data = input.readSync(count * pcm.stride);
    if (data.length != count * pcm.stride) {
      throw const FormatException('Short audio');
    }
    final b = ByteData.sublistView(data);
    for (var frame = count - 1; frame >= 0; frame--) {
      for (var c = 0; c < pcm.channels; c++) {
        // Keep the quiet decay at the end (~-51 dBFS peak).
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
