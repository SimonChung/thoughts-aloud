import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Interleaved PCM as written by the Android and Apple recorders.
class RecordingPcm {
  const RecordingPcm(
    this.rate,
    this.channels,
    this.bits,
    this.floating,
    this.endian,
    this.offset,
    this.size, {
    required this.caf,
  });
  final int rate, channels, bits, offset, size;
  final bool floating, caf;
  final Endian endian;
  int get width => bits ~/ 8;
  int get stride => width * channels;

  static RecordingPcm readWav(RandomAccessFile src) {
    final h = src.readSync(44);
    final b = ByteData.sublistView(h);
    bool tag(int at, String name) =>
        ascii.decode(h.sublist(at, at + 4)) == name;
    const le = Endian.little;
    if (h.length != 44 ||
        !tag(0, 'RIFF') ||
        !tag(8, 'WAVE') ||
        !tag(12, 'fmt ') ||
        b.getUint32(16, le) != 16 ||
        b.getUint16(20, le) != 1 ||
        b.getUint16(22, le) != 1 ||
        b.getUint32(24, le) != 16000 ||
        b.getUint16(32, le) != 2 ||
        b.getUint16(34, le) != 16 ||
        !tag(36, 'data')) {
      throw const FormatException('Unsupported recording WAV');
    }
    final n = b.getUint32(40, le);
    if (n.isOdd || n + 44 != src.lengthSync() || n + 36 != b.getUint32(4, le)) {
      throw const FormatException('Invalid recording length');
    }
    return RecordingPcm(16000, 1, 16, false, le, 44, n, caf: false);
  }

  static RecordingPcm readCaf(RandomAccessFile src) {
    final length = src.lengthSync();
    final header = src.readSync(8);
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
    while (src.positionSync() + 12 <= length) {
      final bytes = src.readSync(12);
      final tag = ascii.decode(bytes.sublist(0, 4));
      final start = src.positionSync();
      var n = ByteData.sublistView(bytes).getInt64(4);
      if (n == -1 && tag == 'data') n = length - start;
      if (n < 0 || start + n > length) {
        throw const FormatException('Invalid CAF chunk');
      }
      if (tag == 'desc' && n >= 32) {
        final desc = src.readSync(32), b = ByteData.sublistView(desc);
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
      src.setPositionSync(start + n);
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

    return RecordingPcm(
      rate,
      channels,
      bits,
      floating,
      (flags & 2) != 0 ? Endian.little : Endian.big,
      offset,
      size,
      caf: true,
    );
  }

  int sample16(ByteData b, int off) {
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
      sample = b.getInt16(off + (endian == Endian.little ? 1 : 0), endian);
    }
    return sample;
  }
}
