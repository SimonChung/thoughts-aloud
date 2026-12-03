import 'package:material_ui/material_ui.dart';

import 'app_language.dart';
import 'appearance.dart';
import 'gemini_api.dart';
import 'gemini_settings.dart';
import 'l10n/l10n.dart';
import 'network_policy.dart';
import 'sync/drive_controller.dart';
import 'sync/drive_settings_page.dart';
import 'usage_analytics.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, this.drive, required this.network});
  final NetworkPolicy network;
  final DriveController? drive;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    return Scaffold(
      body: PageBody(
        child: Column(
          children: [
            PageBar(s.settings, onBack: () => Navigator.pop(context)),
            Expanded(
              child: ListView(
                children: [
                  const _LanguageTile(),
                  ListenableBuilder(
                    listenable: network,
                    builder: (context, _) => SwitchListTile(
                      title: Text(s.allowMobileData),
                      subtitle: Text(s.mobileDataDetail),
                      value: network.allowMobileData,
                      onChanged: !network.loaded || network.saving
                          ? null
                          : (value) async {
                              try {
                                await network.setMobileData(value);
                              } catch (_) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(s.mobileDataSaveError),
                                    ),
                                  );
                                }
                              }
                            },
                    ),
                  ),
                  const UsageAnalyticsTile(),
                  if (drive case final controller?)
                    ListTile(
                      leading: const Icon(Icons.cloud_outlined),
                      title: Text(s.driveTitle),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => DriveSettingsPage(drive: controller),
                        ),
                      ),
                    ),
                  ListTile(
                    leading: const Icon(Icons.auto_awesome_outlined),
                    title: Text(s.geminiEnable),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => const _GeminiSettingsPage(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LanguageTile extends StatelessWidget {
  const _LanguageTile();

  @override
  Widget build(BuildContext context) {
    final language = LanguageScope.of(context);
    final s = context.l10n;
    final change = language.onChanged;
    return ListTile(
      leading: const Icon(Icons.language),
      title: Text(s.appLanguage),
      subtitle: Text(language.selected.label(s)),
      trailing: const Icon(Icons.arrow_drop_down),
      onTap: change == null
          ? null
          : () async {
              final choice = await showDialog<AppLanguage>(
                context: context,
                builder: (dialogContext) {
                  final strings = dialogContext.l10n;
                  return SimpleDialog(
                    title: Text(strings.appLanguage),
                    children: [
                      for (final option in AppLanguage.values)
                        ListTile(
                          title: Text(option.label(strings)),
                          selected: option == language.selected,
                          trailing: option == language.selected
                              ? const Icon(Icons.check)
                              : null,
                          onTap: () => Navigator.pop(dialogContext, option),
                        ),
                    ],
                  );
                },
              );
              if (choice == null || !context.mounted) return;
              try {
                await change(choice);
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(context.l10n.languageSaveError)),
                  );
                }
              }
            },
    );
  }
}

class _GeminiSettingsPage extends StatefulWidget {
  const _GeminiSettingsPage();

  @override
  State<_GeminiSettingsPage> createState() => _GeminiSettingsPageState();
}

class _GeminiSettingsPageState extends State<_GeminiSettingsPage> {
  final keyField = TextEditingController();
  String model = defaultGeminiModel;
  List<String> models = [defaultGeminiModel];
  bool enabled = false, initialized = false, busy = false;
  String? status;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = GeminiScope.of(context);
    if (controller.ready && !controller.storageFailed && !initialized) {
      final saved = controller.settings;
      model = saved.model;
      models = {defaultGeminiModel, model}.toList();
      enabled = saved.enabled;
      initialized = true;
    }
  }

  @override
  void dispose() {
    keyField.dispose();
    super.dispose();
  }

  String keyFor(GeminiController controller) {
    final input = keyField.text.trim();
    return input.isEmpty ? controller.settings.key : input;
  }

  Future<void> run(Future<void> Function(GeminiController) action) async {
    if (busy) return;
    final controller = GeminiScope.of(context);
    setState(() {
      busy = true;
      status = null;
    });
    try {
      await action(controller);
    } on GeminiFailure catch (e) {
      if (mounted) status = geminiErrorMessage(context, e);
    } catch (_) {
      if (mounted) status = context.l10n.geminiStorageError;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> loadModels(GeminiController controller) async {
    final ids = await controller.api.models(keyFor(controller));
    if (!mounted) return;
    models = {model, ...ids}.toList();
    status = context.l10n.geminiModelsLoaded;
  }

  Future<void> test(GeminiController controller) async {
    await controller.api.title(
      keyFor(controller),
      model,
      geminiConnectionSample,
    );
    if (mounted) status = context.l10n.geminiTestOk;
  }

  Future<void> save(GeminiController controller) async {
    final key = keyFor(controller);
    if (enabled && key.isEmpty) throw GeminiFailure.key;
    await controller.save(
      GeminiSettings(key: key, model: model, enabled: enabled),
    );
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  Future<void> remove(GeminiController controller) async {
    await controller.remove();
    if (!mounted) return;
    keyField.clear();
    model = defaultGeminiModel;
    models = [model];
    enabled = false;
    status = context.l10n.geminiRemoved;
  }

  @override
  Widget build(BuildContext context) {
    final controller = GeminiScope.of(context);
    final s = context.l10n;
    final hasKey = controller.settings.key.isNotEmpty;
    final canRequest = !busy && keyFor(controller).isNotEmpty;
    return Scaffold(
      body: PageBody(
        child: Column(
          children: [
            PageBar(s.geminiSettings, onBack: () => Navigator.pop(context)),
            Expanded(
              child: !controller.ready
                  ? const Center(child: CircularProgressIndicator())
                  : controller.storageFailed
                  ? ListView(
                      padding: const EdgeInsets.all(24),
                      children: [
                        Text(s.geminiStorageError),
                        TextButton(
                          onPressed: busy ? null : () => run((c) => c.load()),
                          child: Text(s.retry),
                        ),
                        TextButton(
                          onPressed: busy ? null : () => run(remove),
                          child: Text(s.geminiRemove),
                        ),
                      ],
                    )
                  : PageSections(
                      leading: [
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(s.geminiEnable),
                          value: enabled,
                          onChanged: busy
                              ? null
                              : (v) => setState(() {
                                  enabled = v;
                                  status = null;
                                }),
                        ),
                        Text(s.geminiPrivacy, style: prose),
                        const SizedBox(height: 12),
                        Text(s.geminiDataUse, style: smallText),
                      ],
                      trailing: [
                        TextField(
                          controller: keyField,
                          obscureText: true,
                          enabled: !busy,
                          enableSuggestions: false,
                          autocorrect: false,
                          enableIMEPersonalizedLearning: false,
                          keyboardType: TextInputType.visiblePassword,
                          decoration: InputDecoration(
                            labelText: s.geminiApiKey,
                            helperText: hasKey ? s.geminiKeySaved : null,
                            helperMaxLines: 3,
                            border: const OutlineInputBorder(),
                          ),
                          onChanged: (_) => setState(() => status = null),
                        ),
                        if (hasKey)
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: TextButton(
                              onPressed: busy ? null : () => run(remove),
                              child: Text(s.geminiRemove),
                            ),
                          ),
                        const SizedBox(height: 16),
                        InputDecorator(
                          decoration: InputDecoration(
                            labelText: s.geminiModel,
                            border: const OutlineInputBorder(),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              isExpanded: true,
                              value: model,
                              items: [
                                for (final id in models)
                                  DropdownMenuItem(
                                    value: id,
                                    child: Text(
                                      id,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: busy
                                  ? null
                                  : (id) => setState(() {
                                      model = id!;
                                      status = null;
                                    }),
                            ),
                          ),
                        ),
                        Wrap(
                          children: [
                            TextButton(
                              onPressed: canRequest
                                  ? () => run(loadModels)
                                  : null,
                              child: Text(s.geminiLoadModels),
                            ),
                            TextButton(
                              onPressed: canRequest ? () => run(test) : null,
                              child: Text(s.geminiTest),
                            ),
                          ],
                        ),
                        if (busy) const LinearProgressIndicator(),
                        if (status case final message?)
                          Semantics(
                            liveRegion: true,
                            child: Text(message, style: prose),
                          ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: busy ? null : () => run(save),
                          child: Text(s.saveChanges),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
