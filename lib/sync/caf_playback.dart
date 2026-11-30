import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

/// Android's player accepts PCM WAV. The original CAF remains available for Drive.
Future<String> playableCaf(File input) async {
  final output = File('${input.path}.play.wav');
  if (await output.exists()) return output.path;
  final staging = File('${output.path}.${const Uuid().v4()}.part');
  final src = await input.open();
  try {
    final length = await src.length();
    final header = await src.read(8);
    if (header.length != 8 ||
        ascii.decode(header.sublist(0, 4)) != 'caff' ||
        ByteData.sublistView(header).getUint16(4) != 1) {
      throw const FormatException('Invalid CAF');
    }
    int rate = 0,
        channels = 0,
        bits = 0,
        flags = 0,
        stride = 0,
        offset = -1,
        size = 0;
    while (await src.position() + 12 <= length) {
      final bytes = await src.read(12);
      final tag = ascii.decode(bytes.sublist(0, 4));
      final start = await src.position();
      var n = ByteData.sublistView(bytes).getInt64(4);
      if (n == -1 && tag == 'data') n = length - start;
      if (n < 0 || start + n > length) {
        throw const FormatException('Invalid CAF chunk');
      }
      if (tag == 'desc' && n >= 32) {
        final desc = await src.read(32), b = ByteData.sublistView(desc);
        if (ascii.decode(desc.sublist(8, 12)) != 'lpcm') {
          throw const FormatException('Unsupported CAF codec');
        }
        rate = b.getFloat64(0).round();
        flags = b.getUint32(12);
        stride = b.getUint32(16);
        if (b.getUint32(20) != 1) {
          throw const FormatException('Unsupported PCM packet');
        }
        channels = b.getUint32(24);
        bits = b.getUint32(28);
      } else if (tag == 'data' && n >= 4) {
        offset = start + 4;
        size = n - 4;
      }
      await src.setPosition(start + n);
    }
    final width = bits ~/ 8, floating = (flags & 1) != 0;
    if (offset < 0 ||
        channels < 1 ||
        channels > 32 ||
        rate < 1 ||
        rate > 384000 ||
        stride != width * channels ||
        !(floating ? {32, 64} : {16, 24, 32}).contains(bits) ||
        size % stride != 0) {
      throw const FormatException('Unsupported CAF layout');
    }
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
      final endian = (flags & 2) != 0 ? Endian.little : Endian.big;
      while (size > 0) {
        final bytes = await src.read(math.min(size, width * 16384));
        if (bytes.isEmpty || bytes.length % width != 0) {
          throw const FormatException();
        }
        final b = ByteData.sublistView(bytes),
            converted = Uint8List(bytes.length ~/ width * 2);
        final dest = ByteData.sublistView(converted);
        for (var off = 0; off < bytes.length; off += width) {
          int sample;
          if (floating) {
            final f = bits == 32
                ? b.getFloat32(off, endian)
                : b.getFloat64(off, endian);
            sample = f.isFinite
                ? (f.clamp(-1.0, 1.0) * 32768).round().clamp(-32768, 32767)
                : 0;
          } else if (bits == 16) {
            sample = b.getInt16(off, endian);
          } else if (bits == 32) {
            sample = b.getInt32(off, endian) >> 16;
          } else {
            sample = b.getInt16(
              off + (endian == Endian.little ? 1 : 0),
              endian,
            );
          }
          dest.setInt16(off ~/ width * 2, sample, Endian.little);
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
