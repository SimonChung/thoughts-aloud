import 'package:material_ui/material_ui.dart';

import 'appearance.dart';
import 'card_store.dart';
import 'gemini_api.dart';
import 'gemini_settings.dart';
import 'l10n/l10n.dart';
import 'library_page.dart';
import 'network_policy.dart';

void main() => runApp(const ThoughtsAloudApp());

class ThoughtsAloudApp extends StatefulWidget {
  const ThoughtsAloudApp({super.key, this.store, this.geminiApi});
  final CardStore? store;

  final GeminiApi? geminiApi;

  @override
  State<ThoughtsAloudApp> createState() => _ThoughtsAloudAppState();
}

class _ThoughtsAloudAppState extends State<ThoughtsAloudApp> {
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
    child: MaterialApp(
      onGenerateTitle: (context) => context.l10n.appName,
      debugShowCheckedModeBanner: false,
      theme: appTheme(),
      supportedLocales: const [
        Locale('en'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      ],
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: LibraryPage(store: widget.store, network: network),
    ),
  );
}
