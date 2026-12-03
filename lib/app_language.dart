import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'l10n/l10n.dart';

const languageChannel = MethodChannel(
  'io.github.simonchung.thoughts_aloud/language',
);

enum AppLanguage {
  system(null),
  english(Locale('en')),
  traditionalChinese(
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
  );

  const AppLanguage(this.locale);
  final Locale? locale;
  static final supportedLocales = [
    for (final language in values) ?language.locale,
  ];

  String label(AppLocalizations s) => switch (this) {
    system => s.followSystem,
    english => s.englishName,
    traditionalChinese => s.traditionalChineseName,
  };

  static Future<AppLanguage> load() async {
    try {
      final tag = await languageChannel.invokeMethod<String>('read');
      return values.firstWhere(
        (language) => language.locale?.toLanguageTag() == tag,
        orElse: () => system,
      );
    } on PlatformException {
      return system;
    } on MissingPluginException {
      return system;
    }
  }

  Future<void> save() =>
      languageChannel.invokeMethod<void>('write', locale?.toLanguageTag());
}

class LanguageScope extends InheritedWidget {
  const LanguageScope({
    required this.selected,
    required this.onChanged,
    required super.child,
    super.key,
  });

  final AppLanguage selected;
  final Future<void> Function(AppLanguage)? onChanged;

  static LanguageScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LanguageScope>()!;

  @override
  bool updateShouldNotify(LanguageScope oldWidget) =>
      selected != oldWidget.selected || onChanged != oldWidget.onChanged;
}
