import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'appearance.dart';
import 'card_editor.dart';
import 'cards.dart';
import 'voice_media.dart';
import 'l10n/l10n.dart';
import 'network_policy.dart';
import 'sync/drive_controller.dart';
import 'sync/caf_playback.dart';

class DetailPage extends StatefulWidget {
  const DetailPage({
    super.key,
    required this.card,
    required this.library,
    this.drive,
  });
  final DriveController? drive;
  final VoiceCard card;
  final CardLibrary library;
  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> with WidgetsBindingObserver {
  static const shareChannel = MethodChannel(
    'io.github.simonchung.thoughts_aloud/share',
  );
  final actionsButtonKey = GlobalKey();
  Timer? timer;
  int position = 0;
  int positionMs = 0;
  bool pending = false;
  bool polling = false;
  bool showCues = false;
  bool deleting = false;
  int generation = 0;
  String? get audioPath => switch (widget.card) {
    RecordedCard(:final audioPath) => audioPath,
    _ => null,
  };
  String? playingPath;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void pause() {
    generation++;
    final path = playingPath ?? audioPath;
    if (path != null) {
      unawaited(voiceChannel.invokeMethod<void>('stopPlayer', {'path': path}));
    }
    timer?.cancel();
    timer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && (timer != null || pending)) {
      setState(pause);
    }
  }

  Future<void> togglePlay() async {
    if (pending) return;
    var path = audioPath;
    if (path == null) {
      togglePreview();
      return;
    }
    if (timer != null) {
      setState(pause);
      return;
    }
    final token = ++generation;
    setState(() => pending = true);
    try {
      if (widget.drive?.store != null) {
        path = await widget.drive!.play(widget.card.id);
        if (Platform.isAndroid && path.endsWith('.caf')) {
          path = await playableCaf(File(path));
        }
        if (!mounted || token != generation) return;
      }
      final resolved = path;
      playingPath = resolved;
      if (position >= widget.card.seconds) {
        positionMs = 0;
        position = 0;
      }
      await voiceChannel.invokeMethod<void>('play', {
        'path': path,
        'position': positionMs,
      });
      if (!mounted || generation != token) return;
      setState(
        () => timer = Timer.periodic(
          const Duration(milliseconds: 180),
          (_) => refreshPlayer(resolved, token),
        ),
      );
    } catch (error) {
      if (mounted && generation == token) {
        playbackError(
          error == NetworkBlock.wifiRequired ? context.l10n.wifiRequired : null,
        );
      }
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  Future<void> refreshPlayer(String path, int token) async {
    if (polling) return;
    polling = true;
    try {
      final data = (await voiceChannel.invokeMapMethod<String, dynamic>(
        'player',
        {'path': path},
      ))!;
      if (!mounted || generation != token) return;
      setState(() {
        positionMs = data['position'] as int;
        position = (positionMs ~/ 1000).clamp(0, widget.card.seconds);
        if (data['playing'] != true) {
          if (data['completed'] == true) position = widget.card.seconds;
          pause();
        }
      });
    } catch (_) {
      if (mounted && generation == token) {
        setState(pause);
        playbackError();
      }
    } finally {
      polling = false;
    }
  }

  String cueTime(int milliseconds) =>
      '${timecode(milliseconds ~/ 1000)}.${(milliseconds % 1000).toString().padLeft(3, '0')}';

  void playbackError([String? message]) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(message ?? context.l10n.playError)));

  void openEditor(VoiceCard card) {
    setState(pause);
    final initialText = card.text(context.l10n);
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => EditCardPage(
          library: widget.library,
          card: card,
          initialText: initialText,
        ),
      ),
    );
  }

  Future<void> resolveConflict(VoiceCard card, String field) async {
    final h = widget.drive?.store?.histories[card.id];
    if (h == null) return;
    final base = h.versions;
    final s = context.l10n;
    final chosen = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text(
          s.driveConflict(field == 'title' ? s.cardTitle : s.transcript),
        ),
        children: [
          for (final value in h.choices(field).cast<String>())
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, value),
              child: Text(value.isEmpty ? s.driveEmpty : value),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    try {
      await widget.library.updateText(card, (
        title: field == 'title' ? chosen : null,
        transcript: field == 'transcript' ? chosen : null,
      ), base: base);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.saveError)));
      }
    }
  }

  Future<void> confirmDelete(VoiceCard card) async {
    setState(pause);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final strings = context.l10n;
        return AlertDialog(
          scrollable: true,
          title: Text(strings.deleteCardTitle(card.text(strings).title)),
          content: Text(
            widget.drive?.store != null
                ? strings.driveDelete
                : card is RecordedCard
                ? strings.deleteRecordingMessage
                : strings.deleteSampleMessage,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(strings.cancelDelete),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              child: Text(strings.deleteCard),
            ),
          ],
        );
      },
    );
    if (!mounted || confirmed != true) return;
    setState(() => deleting = true);
    try {
      await widget.library.delete(card);
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (_) {
      if (!mounted) return;
      setState(() => deleting = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.deleteError)));
    }
  }

  Future<void> setArchived(VoiceCard card, bool archived) async {
    setState(pause);
    try {
      await widget.library.setArchived(card, archived);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.saveError)));
      }
    }
  }

  Future<void> toggleBookmark(VoiceCard card) async {
    try {
      await widget.library.toggleBookmark(card);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.saveError)));
      }
    }
  }

  Future<void> shareTranscript(CardText text) async {
    final button =
        actionsButtonKey.currentContext!.findRenderObject() as RenderBox;
    final origin = button.localToGlobal(button.size.center(Offset.zero));
    try {
      await shareChannel.invokeMethod<void>('shareText', {
        'text': '${text.title}\n\n${text.transcript}',
        'x': origin.dx,
        'y': origin.dy,
      });
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.shareError)));
      }
    }
  }

  Widget cardActions(VoiceCard card, CardText text) {
    final strings = context.l10n;
    final library = widget.library;
    final busy = library.saving(card);
    final saved = library.isSaved(card);
    final archived = library.isArchived(card);
    final errorColor = Theme.of(context).colorScheme.error;
    return MenuAnchor(
      consumeOutsideTap: true,
      builder: (context, controller, child) => PopScope(
        canPop: !controller.isOpen,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && controller.isOpen) controller.close();
        },
        child: IconButton(
          key: actionsButtonKey,
          tooltip: strings.cardActions,
          icon: const Icon(Icons.more_vert),
          onPressed: busy
              ? null
              : controller.isOpen
              ? controller.close
              : controller.open,
        ),
      ),
      menuChildren: [
        MenuItemButton(
          leadingIcon: const Icon(Icons.edit_outlined),
          onPressed: busy ? null : () => openEditor(card),
          child: Text(strings.editSavedCard),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.share_outlined),
          onPressed: busy || text.transcript.trim().isEmpty
              ? null
              : () => shareTranscript(text),
          child: Text(strings.shareTranscript),
        ),
        MenuItemButton(
          leadingIcon: Icon(saved ? Icons.bookmark : Icons.bookmark_outline),
          onPressed: busy ? null : () => toggleBookmark(card),
          child: Text(saved ? strings.removeBookmark : strings.addBookmark),
        ),
        MenuItemButton(
          leadingIcon: Icon(
            archived ? Icons.unarchive_outlined : Icons.archive_outlined,
          ),
          onPressed: busy ? null : () => setArchived(card, !archived),
          child: Text(archived ? strings.unarchiveCard : strings.archiveCard),
        ),
        const Divider(height: 1),
        MenuItemButton(
          leadingIcon: const Icon(Icons.delete_outline),
          style: MenuItemButton.styleFrom(
            foregroundColor: errorColor,
            iconColor: errorColor,
          ),
          onPressed: busy ? null : () => confirmDelete(card),
          child: Text(strings.deleteCard),
        ),
      ],
    );
  }

  void togglePreview() {
    setState(() {
      if (timer != null) {
        pause();
        return;
      }
      if (position >= widget.card.seconds) position = 0;
      final start = position;
      timer = Timer.periodic(const Duration(seconds: 1), (tick) {
        setState(() {
          position = (start + tick.tick).clamp(0, widget.card.seconds);
          if (position >= widget.card.seconds) pause();
        });
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    pause();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = widget.library;
    final strings = context.l10n;
    final local = MaterialLocalizations.of(context);
    final page = ListenableBuilder(
      listenable: library,
      builder: (context, _) {
        final card = library.cardById(widget.card.id);
        if (card == null) {
          return Scaffold(
            appBar: AppBar(),
            body: Center(child: Text(strings.driveRemoved)),
          );
        }
        final history = widget.drive?.store?.histories[card.id];
        final unavailable =
            card is RecordedCard &&
            card.audioPath.isEmpty &&
            history?.value('audio') == null;
        final text = card.text(strings);
        final related = library.related(card).toList();
        return Scaffold(
          body: PageBody(
            child: Column(
              children: [
                PageBar(
                  strings.voiceCard,
                  onBack: () => Navigator.pop(context),
                  trailing: cardActions(card, text),
                ),
                Expanded(
                  child: PageSections(
                    spacing: 20,
                    leading: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.asset(
                          'assets/art/${card.cover.name}-cover.png',
                          height: 108,
                          fit: BoxFit.fill,
                          excludeFromSemantics: true,
                        ),
                      ),
                      const SizedBox(height: 15),
                      Text(text.title, style: heading(27)),
                      if (history != null)
                        for (final field in ['title', 'transcript'])
                          if (history.choices(field).length > 1)
                            OutlinedButton(
                              onPressed: () => resolveConflict(card, field),
                              child: Text(
                                strings.driveConflict(
                                  field == 'title'
                                      ? strings.cardTitle
                                      : strings.transcript,
                                ),
                              ),
                            ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 3,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            strings.cardMetadata(
                              local.formatShortDate(card.createdAt),
                              local.formatTimeOfDay(
                                TimeOfDay.fromDateTime(card.createdAt),
                                alwaysUse24HourFormat:
                                    MediaQuery.alwaysUse24HourFormatOf(context),
                              ),
                            ),
                            style: smallText,
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              border: Border.all(color: line),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              card.topic.label(strings),
                              style: smallText,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 15),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xffedf0e3),
                          border: Border.all(color: line),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            IconButton.filled(
                              onPressed: pending || unavailable
                                  ? null
                                  : togglePlay,
                              tooltip: timer == null
                                  ? (audioPath == null
                                        ? strings.playDemo
                                        : strings.playAudio)
                                  : (audioPath == null
                                        ? strings.pauseDemo
                                        : strings.pauseAudio),
                              icon: Icon(
                                timer == null ? Icons.play_arrow : Icons.pause,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  SizedBox(
                                    height: 30,
                                    child: CustomPaint(
                                      painter: Waveform(
                                        progress: card.seconds == 0
                                            ? 0
                                            : position / card.seconds,
                                      ),
                                    ),
                                  ),
                                  Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    spacing: 4,
                                    children: [
                                      Text(
                                        unavailable
                                            ? strings.driveAudioLocal
                                            : audioPath == null
                                            ? strings.playbackPreview
                                            : strings.recordedAudio,
                                        style: smallText,
                                      ),
                                      Text(
                                        strings.playbackTime(
                                          timecode(position),
                                          timecode(card.seconds),
                                        ),
                                        style: smallText,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    trailing: [
                      Text(strings.transcript, style: heading(20)),
                      const SizedBox(height: 8),
                      Text(
                        text.transcript.isEmpty
                            ? strings.noTranscript
                            : text.transcript,
                        style: prose,
                      ),
                      const SizedBox(height: 20),
                      if (card is RecordedCard && card.cues.isNotEmpty) ...[
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton.icon(
                            onPressed: () =>
                                setState(() => showCues = !showCues),
                            icon: Icon(
                              showCues ? Icons.expand_less : Icons.expand_more,
                            ),
                            label: Text(
                              card.cues.length == 1 && card.cues.first.estimated
                                  ? strings.estimatedSpeechTimestamps
                                  : strings.speechTimestamps,
                            ),
                          ),
                        ),
                        if (showCues)
                          SelectableText(
                            card.cues
                                .map((cue) {
                                  final end = cue.endMs;
                                  final time = end == null
                                      ? cueTime(cue.startMs)
                                      : '${cueTime(cue.startMs)} – ${cueTime(end)}';
                                  final approximate =
                                      card.cues.length > 1 && cue.estimated;
                                  return '${approximate ? '≈ ' : ''}$time   ${cue.text}';
                                })
                                .join('\n'),
                            style: prose,
                          ),
                        const SizedBox(height: 12),
                      ],
                      Text(strings.relatedCards, style: heading(20)),
                      const SizedBox(height: 6),
                      if (related.isEmpty)
                        Text(strings.noRelatedCards, style: smallText),
                      for (final other in related)
                        CardTile(
                          other,
                          saved: library.isSaved(other),
                          compact: true,
                          onOpen: () {
                            setState(pause);
                            Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => DetailPage(
                                  card: other,
                                  library: library,
                                  drive: widget.drive,
                                ),
                              ),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    return PopScope(
      canPop: !deleting,
      child: AbsorbPointer(absorbing: deleting, child: page),
    );
  }
}
