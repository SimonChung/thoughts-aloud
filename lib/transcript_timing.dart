/// A recognizer's word or phrase on the saved audio timeline.
class SpeechCue {
  const SpeechCue(
    this.text,
    this.startMs,
    this.endMs, {
    this.estimated = false,
  });
  final bool estimated;
  final String text;
  final int startMs;
  // Android word timing reports starts only.
  final int? endMs;

  Map<String, Object> toJson() => {
    'text': text,
    if (estimated) 'estimated': true,
    'startMs': startMs,
    'endMs': ?endMs,
  };

  SpeechCue shifted(int offset) => SpeechCue(
    text,
    startMs - offset,
    endMs == null ? null : endMs! - offset,
    estimated: estimated,
  );

  static List<SpeechCue> read(Object? raw) {
    if (raw is! List) return const [];
    final cues = <SpeechCue>[];
    for (final value in raw) {
      if (value is! Map) return const [];
      final text = value['text'],
          start = value['startMs'],
          end = value['endMs'];
      if (text is! String ||
          text.trim().isEmpty ||
          start is! int ||
          start < 0 ||
          (cues.isNotEmpty && start < cues.last.startMs) ||
          (end != null && (end is! int || end <= start))) {
        return const [];
      }
      cues.add(
        SpeechCue(
          text,
          start,
          end as int?,
          estimated: value['estimated'] == true,
        ),
      );
    }
    return cues;
  }
}
