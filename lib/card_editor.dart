import 'package:material_ui/material_ui.dart';

import 'appearance.dart';
import 'cards.dart';
import 'l10n/l10n.dart';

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
  });
  final TextEditingController title, transcript;
  final int seconds;
  final String headingText, saveLabel;
  final bool busy;
  final VoidCallback onSave;
  final ValueChanged<String>? onTranscriptChanged;
  @override
  State<CardEditor> createState() => _CardEditorState();
}

class _CardEditorState extends State<CardEditor> {
  final titleField = GlobalKey();
  final transcriptField = GlobalKey();
  bool showValidation = false;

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
      await widget.library.updateText(widget.card, changes);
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
