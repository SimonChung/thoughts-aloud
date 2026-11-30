import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'appearance.dart';
import 'cards.dart';
import 'gemini_api.dart';
import 'gemini_settings.dart';
import 'l10n/l10n.dart';
import 'voice_media.dart';

class CardEditor extends StatefulWidget {
  const CardEditor({
    super.key,
    required this.title,
    required this.transcript,
    required this.seconds,
    required this.headingText,
    required this.saveLabel,
    required this.busy,
    required this.onSave,
    this.onTranscriptChanged,
    this.suggestOnOpen = false,
  });
  final TextEditingController title, transcript;
  final int seconds;
  final String headingText, saveLabel;
  final bool busy, suggestOnOpen;
  final VoidCallback onSave;
  final ValueChanged<String>? onTranscriptChanged;
  @override
  State<CardEditor> createState() => _CardEditorState();
}

class _CardEditorState extends State<CardEditor> {
  final titleField = GlobalKey();
  final transcriptField = GlobalKey();
  bool showValidation = false;

  bool generating = false;
  bool usingGemini = false;
  int revision = 0;
  String? suggestion;
  bool get supportsTitles => defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    lastTranscript = widget.transcript.text;
    lastTitle = widget.title.text;
    widget.transcript.addListener(textChanged);
    widget.title.addListener(textChanged);
    if (supportsTitles && widget.suggestOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(generate(automatic: true));
      });
    }
  }

  String lastTranscript = '', lastTitle = '';

  void textChanged() {
    final transcript = widget.transcript.text;
    final title = widget.title.text;
    if (transcript == lastTranscript && title == lastTitle) return;
    lastTranscript = transcript;
    lastTitle = title;
    setState(() {
      revision++;
      suggestion = null;
    });
  }

  @override
  void dispose() {
    widget.transcript.removeListener(textChanged);
    widget.title.removeListener(textChanged);
    if (generating && !usingGemini) {
      unawaited(voiceChannel.invokeMethod<void>('cancelCardTitle'));
    }
    super.dispose();
  }

  Future<void> generate({bool automatic = false, bool cloud = false}) async {
    final text = widget.transcript.text.trim();
    if (text.isEmpty || generating || widget.busy) return;
    final started = revision;
    final controller = GeminiScope.of(context);
    final settings = controller.settings;
    if (cloud && !settings.canSuggest) return;
    setState(() {
      generating = true;
      usingGemini = cloud;
      suggestion = null;
    });
    try {
      final response = cloud
          ? await controller.api.title(settings.key, settings.model, text)
          : await voiceChannel.invokeMethod<String>('suggestCardTitle', {
              'transcript': text,
            });
      if (!mounted || revision != started || widget.busy) return;
      final title = response?.trim();
      if (title == null ||
          title.isEmpty ||
          title.contains('\n') ||
          title.characters.length > 100) {
        throw PlatformException(code: 'titleFailed');
      }
      setState(() => suggestion = title);
    } on GeminiFailure catch (error) {
      if (mounted && revision == started) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(geminiErrorMessage(context, error))),
        );
      }
    } on PlatformException catch (error) {
      if (mounted && !automatic && revision == started) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error.code == 'modelUnavailable'
                  ? context.l10n.titleModelUnavailable
                  : context.l10n.titleFailed,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => generating = false);
    }
  }

  void submit() {
    if (widget.title.text.trim().isEmpty) {
      setState(() => showValidation = true);
      return;
    }
    widget.onSave();
  }

  @override
  Widget build(BuildContext context) => Form(
    autovalidateMode: showValidation
        ? AutovalidateMode.always
        : AutovalidateMode.disabled,
    child: PageSections(
      spacing: 16,
      leading: [
        Text(widget.headingText, style: heading(32)),
        const SizedBox(height: 8),
        Text(
          context.l10n.recordedDuration(timecode(widget.seconds)),
          style: smallText,
        ),
        const SizedBox(height: 24),
        TextFormField(
          key: titleField,
          controller: widget.title,
          readOnly: widget.busy,
          maxLength: 100,
          decoration: InputDecoration(
            labelText: context.l10n.cardTitle,
            border: const OutlineInputBorder(),
          ),
          textInputAction: TextInputAction.next,
          validator: (s) =>
              (s ?? '').trim().isEmpty ? context.l10n.missingTitle : null,
        ),
        if (supportsTitles)
          TextButton(
            onPressed:
                widget.busy ||
                    generating ||
                    widget.transcript.text.trim().isEmpty
                ? null
                : generate,
            child: Text(
              generating && !usingGemini
                  ? context.l10n.suggestingTitle
                  : context.l10n.suggestTitle,
            ),
          ),
        if (GeminiScope.of(context).settings.canSuggest)
          TextButton(
            onPressed:
                widget.busy ||
                    generating ||
                    widget.transcript.text.trim().isEmpty
                ? null
                : () => generate(cloud: true),
            child: Text(
              generating && usingGemini
                  ? context.l10n.geminiGenerating
                  : context.l10n.geminiSuggest,
            ),
          ),
        if (suggestion case final proposed?)
          TextButton(
            onPressed: widget.busy ? null : () => widget.title.text = proposed,
            child: Text(context.l10n.useTitle(proposed)),
          ),
      ],
      trailing: [
        TextFormField(
          key: transcriptField,
          controller: widget.transcript,
          readOnly: widget.busy,
          minLines: 5,
          maxLines: null,
          style: prose,
          onChanged: widget.onTranscriptChanged,
          decoration: InputDecoration(
            labelText: context.l10n.transcript,
            alignLabelWithHint: true,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: widget.busy ? null : submit,
          icon: const Icon(Icons.check),
          label: Text(widget.saveLabel),
        ),
      ],
    ),
  );
}

class EditCardPage extends StatefulWidget {
  const EditCardPage({
    super.key,
    required this.library,
    required this.card,
    required this.initialText,
  });
  final CardLibrary library;
  final VoiceCard card;
  final CardText initialText;

  @override
  State<EditCardPage> createState() => _EditCardPageState();
}

class _EditCardPageState extends State<EditCardPage> {
  late final Map<String, List<String>>? baseVersions;
  @override
  void initState() {
    super.initState();
    baseVersions = widget.library.store.editVersions(widget.card.id);
  }

  late final title = TextEditingController(text: widget.initialText.title);
  late final transcript = TextEditingController(
    text: widget.initialText.transcript,
  );
  bool saving = false;

  @override
  void dispose() {
    title.dispose();
    transcript.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    final before = widget.initialText;
    final changes = (
      title: title.text == before.title ? null : title.text.trim(),
      transcript: transcript.text == before.transcript
          ? null
          : transcript.text.trim(),
    );
    if (changes.title == null && changes.transcript == null) {
      Navigator.pop(context);
      return;
    }
    setState(() => saving = true);
    try {
      await widget.library.updateText(widget.card, changes, base: baseVersions);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.saveError)));
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: Scaffold(
      body: PageBody(
        child: Column(
          children: [
            PageBar(
              context.l10n.voiceCard,
              onBack: () {
                if (!saving) Navigator.pop(context);
              },
            ),
            Expanded(
              child: CardEditor(
                title: title,
                transcript: transcript,
                seconds: widget.card.seconds,
                headingText: context.l10n.editSavedCard,
                saveLabel: context.l10n.saveChanges,
                busy: saving,
                onSave: save,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
