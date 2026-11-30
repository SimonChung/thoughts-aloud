import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import '../recording_pcm.dart';

/// Android's player accepts PCM WAV. The original CAF remains available for Drive.
Future<String> playableCaf(File input) async {
  final output = File('${input.path}.play.wav');
  if (await output.exists()) return output.path;
  final staging = File('${output.path}.${const Uuid().v4()}.part');
  final src = await input.open();
  try {
    final pcm = RecordingPcm.readCaf(src);
    final width = pcm.width,
        rate = pcm.rate,
        channels = pcm.channels,
        offset = pcm.offset;
    var size = pcm.size;
    final dataSize = size ~/ width * 2;
    if (dataSize + 36 > 0xffffffff) {
      throw const FormatException('Recording exceeds WAV limit');
    }
    final headerBytes = Uint8List(44), wav = ByteData.sublistView(headerBytes);
    void word(int at, String text) =>
        headerBytes.setAll(at, ascii.encode(text));
    word(0, 'RIFF');
    wav.setUint32(4, dataSize + 36, Endian.little);
    word(8, 'WAVE');
    word(12, 'fmt ');
    wav.setUint32(16, 16, Endian.little);
    wav.setUint16(20, 1, Endian.little);
    wav.setUint16(22, channels, Endian.little);
    wav.setUint32(24, rate, Endian.little);
    wav.setUint32(28, rate * channels * 2, Endian.little);
    wav.setUint16(32, channels * 2, Endian.little);
    wav.setUint16(34, 16, Endian.little);
    word(36, 'data');
    wav.setUint32(40, dataSize, Endian.little);
    final sink = await staging.open(mode: FileMode.write);
    try {
      await sink.writeFrom(headerBytes);
      await src.setPosition(offset);
      while (size > 0) {
        final bytes = await src.read(math.min(size, width * 16384));
        if (bytes.isEmpty || bytes.length % width != 0) {
          throw const FormatException();
        }
        final b = ByteData.sublistView(bytes),
            converted = Uint8List(bytes.length ~/ width * 2);
        final dest = ByteData.sublistView(converted);
        for (var off = 0; off < bytes.length; off += width) {
          dest.setInt16(off ~/ width * 2, pcm.sample16(b, off), Endian.little);
        }
        await sink.writeFrom(converted);
        size -= bytes.length;
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    await staging.rename(output.path);
    return output.path;
  } finally {
    await src.close();
    if (await staging.exists()) await staging.delete();
  }
}
