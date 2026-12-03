import 'package:material_ui/material_ui.dart';

import 'app_language.dart';
import 'usage_analytics.dart';
import 'appearance.dart';
import 'card_store.dart';
import 'gemini_api.dart';
import 'gemini_settings.dart';
import 'l10n/l10n.dart';
import 'library_page.dart';
import 'network_policy.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  UsageAnalytics.start();
  runApp(ThoughtsAloudApp(initialLanguage: await AppLanguage.load()));
}

class ThoughtsAloudApp extends StatefulWidget {
  const ThoughtsAloudApp({
    super.key,
    this.store,
    this.geminiApi,
    this.initialLanguage = AppLanguage.system,
  });
  final AppLanguage initialLanguage;
  final CardStore? store;

  final GeminiApi? geminiApi;

  @override
  State<ThoughtsAloudApp> createState() => _ThoughtsAloudAppState();
}

class _ThoughtsAloudAppState extends State<ThoughtsAloudApp> {
  late AppLanguage language = widget.initialLanguage;
  bool savingLanguage = false;

  Future<void> changeLanguage(AppLanguage value) async {
    if (savingLanguage || value == language) return;
    setState(() => savingLanguage = true);
    try {
      await value.save();
      if (mounted) language = value;
    } finally {
      if (mounted) setState(() => savingLanguage = false);
    }
  }

  late final network = NetworkPolicy();
  late final controller = GeminiController(
    widget.geminiApi ?? GeminiApi(network),
  )..load();

  @override
  void dispose() {
    controller.dispose();
    network.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GeminiScope(
    controller: controller,
    child: LanguageScope(
      selected: language,
      onChanged: savingLanguage ? null : changeLanguage,
      child: MaterialApp(
        onGenerateTitle: (context) => context.l10n.appName,
        debugShowCheckedModeBanner: false,
        theme: appTheme(),
        locale: language.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: LibraryPage(store: widget.store, network: network),
      ),
    ),
  );
}
