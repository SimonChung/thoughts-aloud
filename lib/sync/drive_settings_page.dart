import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import 'drive_controller.dart';

String driveMessage(AppLocalizations s, DriveStatus status) => switch (status) {
  DriveStatus.local => s.driveLocal,
  DriveStatus.waiting => s.driveWaiting,
  DriveStatus.wifiRequired => s.wifiRequired,
  DriveStatus.working => s.driveWorking,
  DriveStatus.current => s.driveCurrent,
  DriveStatus.reconnect => s.driveReconnect,
  DriveStatus.full => s.driveFull,
  DriveStatus.cleared => s.driveCleared,
  DriveStatus.update => s.driveUpdate,
  DriveStatus.error => s.driveError,
};

class DriveSettingsPage extends StatefulWidget {
  const DriveSettingsPage({super.key, required this.drive});
  final DriveController drive;
  @override
  State<DriveSettingsPage> createState() => _DriveSettingsPageState();
}

class _DriveSettingsPageState extends State<DriveSettingsPage> {
  bool busy = false;
  String? error;
  Future<void> action(Future<void> Function() work) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await work();
    } catch (e) {
      if (mounted &&
          !(e is GoogleSignInException &&
              e.code == GoogleSignInExceptionCode.canceled)) {
        setState(
          () => error = e is FirebaseException
              ? context.l10n.googleLoginError
              : driveMessage(context.l10n, widget.drive.describe(e)),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> confirm(String title, String detail, String button) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(detail),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(c.l10n.cancelDelete),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(button),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> connect() async {
    final d = widget.drive;
    final preview = await d.preview();
    var adopted = false;
    try {
      if (!mounted) return;
      final s = context.l10n;
      final already = await preview.store.pref('imported') == '1';
      var merge = false;
      var upload = await preview.store.pref('uploadAudio') == '1';
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => StatefulBuilder(
          builder: (c, change) => AlertDialog(
            scrollable: true,
            title: Text(s.driveReview),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(preview.account.email),
                const SizedBox(height: 12),
                Text(
                  s.driveCounts(preview.local.cards.length, preview.cloudCount),
                ),
                if (!already)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.driveMerge),
                    subtitle: Text(s.driveMergeDetail),
                    value: merge,
                    onChanged: (v) => change(() => merge = v ?? false),
                  ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.driveUploadAudio),
                  subtitle: Text(s.driveEstimate(preview.estimate(merge))),
                  value: upload,
                  onChanged: (v) => change(() => upload = v ?? false),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: Text(s.cancelDelete),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: Text(s.driveStart),
              ),
            ],
          ),
        ),
      );
      if (ok != true || !mounted) return;
      await d.connect(preview, merge: merge, upload: upload);
      adopted = true;
    } finally {
      if (!adopted) preview.remote.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.drive, s = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(s.driveTitle)),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: d,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(s.drivePrivacy),
              const SizedBox(height: 16),
              if (d.googleIdentity == null ||
                  (d.owner != null && d.googleIdentity?.uid != d.owner))
                FilledButton.icon(
                  onPressed: busy ? null : () => action(d.signIn),
                  icon: const Icon(Icons.person_outline),
                  label: Text(s.googleLogin),
                ),
              if (d.store == null && d.googleIdentity != null) ...[
                Text(d.googleIdentity?.email ?? ''),
                FilledButton.icon(
                  onPressed: busy ? null : () => action(connect),
                  icon: const Icon(Icons.cloud_outlined),
                  label: Text(s.enableDrive),
                ),
                TextButton(
                  onPressed: busy ? null : () => action(d.disconnect),
                  child: Text(s.googleLogout),
                ),
              ],
              if (d.store != null) ...[
                Text(
                  d.email ?? '',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Semantics(
                  liveRegion: true,
                  child: Text(driveMessage(s, d.status)),
                ),
                Text(s.drivePending(d.pending, d.pendingAudio)),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.driveUploadAudio),
                  subtitle: Text(s.driveAudioDetail),
                  value: d.audio,
                  onChanged: busy
                      ? null
                      : (v) => action(() async {
                          if (v) {
                            final sizes = await d.store!.originalSizes();
                            final mb =
                                sizes.values.fold(0, (a, b) => a + b) / 1048576;
                            if (!mounted ||
                                !await confirm(
                                  s.driveUploadAudio,
                                  s.driveEstimate(
                                    '${sizes.length} · ${mb.toStringAsFixed(1)} MB',
                                  ),
                                  s.driveUploadAudio,
                                )) {
                              return;
                            }
                          }
                          await d.setAudio(v);
                        }),
                ),
                for (final draft in d.recovered)
                  ListTile(
                    title: Text(s.driveRecovery),
                    subtitle: Text(draft['title'] as String),
                    onTap: busy
                        ? null
                        : () => action(() async {
                            final keep = await showDialog<bool>(
                              context: context,
                              builder: (c) => AlertDialog(
                                scrollable: true,
                                title: Text(draft['title'] as String),
                                content: SelectableText(
                                  draft['transcript'] as String,
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(c),
                                    child: Text(s.cancelDelete),
                                  ),
                                  TextButton(
                                    onPressed: () => Navigator.pop(c, false),
                                    child: Text(s.driveDiscard),
                                  ),
                                  FilledButton(
                                    onPressed: () => Navigator.pop(c, true),
                                    child: Text(s.driveSaveCopy),
                                  ),
                                ],
                              ),
                            );
                            if (keep != null) {
                              await d.store!.recover(
                                draft['id'] as String,
                                keep: keep,
                              );
                              await d.sync();
                            }
                          }),
                  ),
                if (d.status == DriveStatus.reconnect)
                  FilledButton(
                    onPressed: busy ? null : () => action(connect),
                    child: Text(s.driveConnect),
                  )
                else if (d.status == DriveStatus.cleared)
                  FilledButton(
                    onPressed: busy
                        ? null
                        : () => action(() async {
                            if (await confirm(
                              s.driveReset,
                              s.driveCleared,
                              s.driveReset,
                            )) {
                              await d.resetCloud();
                            }
                          }),
                    child: Text(s.driveReset),
                  )
                else
                  OutlinedButton(
                    onPressed: busy || d.status == DriveStatus.working
                        ? null
                        : () => action(d.sync),
                    child: Text(s.driveSyncNow),
                  ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => action(() async {
                          if (await confirm(
                            s.driveDisconnect,
                            s.driveDisconnectDetail(d.pending, d.pendingAudio),
                            s.driveDisconnect,
                          )) {
                            await d.disconnect();
                          }
                        }),
                  child: Text(s.driveDisconnect),
                ),
              ],
              if (busy || d.status == DriveStatus.working)
                LinearProgressIndicator(value: d.progress),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
