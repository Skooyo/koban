import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../backup/backup_file.dart';
import '../../backup/backups.dart';
import '../../backup/drive_backups.dart';
import '../../data/user_error.dart';
import '../../ui/date_labels.dart';
import '../../ui/kit.dart';
import 'settings_widgets.dart';

String paymentCount(int n) => n == 1 ? '1 payment' : '$n payments';

/// Backup: the weekly backup to Google Drive, backup files, the restore and the spreadsheet.
/// With [restoreOnly] it shows only the two ways to restore, for the first start.
/// It closes itself with true after a restore there.
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key, this.restoreOnly = false});

  final bool restoreOnly;

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  Backups? _backups;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_backups == null) {
      _backups = AppScope.of(context).backups;
      unawaited(_backups!.load());
    }
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// Runs [work] and shows the text of its error.
  Future<void> _try(Future<void> Function() work) async {
    try {
      await work();
    } on KobanUserError catch (e) {
      _say(e.message);
    }
  }

  Future<void> _connect() async {
    final b = _backups!;
    final error = await b.connect();
    if (error != null) return _say(error);
    if (b.email != null) _say('Weekly backup is on.');
  }

  Future<void> _backUpNow() async =>
      _say(await _backups!.backUpNow() ?? 'Backed up to Google Drive.');

  Future<void> _saveFile() => _try(() async {
    if (await _backups!.saveFile()) _say('Backup file saved.');
  });

  Future<void> _saveCsv() => _try(() async {
    if (await _backups!.saveCsv()) _say('Spreadsheet saved.');
  });

  Future<void> _restoreDrive() => _try(() async {
    final b = _backups!;
    final list = await b.listDrive();
    if (list == null || !mounted) return;
    if (list.isEmpty) return _say('There is no Koban backup in that account.');
    final picked = await showDialog<DriveBackup>(
      context: context,
      builder: (context) => SimpleDialog(
        backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
        title: const Text('Pick a backup'),
        children: [
          for (final d in list)
            KobanRow(
              title: dateTimeLabel(d.madeAt.millisecondsSinceEpoch),
              subtitle: paymentCount(d.payments),
              onTap: () => Navigator.pop(context, d),
            ),
        ],
      ),
    );
    if (picked == null) return;
    await _restore(await b.download(picked));
  });

  Future<void> _restoreFile() => _try(() async {
    final file = await _backups!.pickFile();
    if (file != null) await _restore(file);
  });

  Future<void> _restore(File file) async {
    final b = _backups!;
    final BackupInfo info;
    try {
      info = await b.read(file);
      final here = await b.countPayments();
      if (!mounted) return;
      if (!await _askRestore(info, here)) return;
      await b.restore(file);
    } finally {
      if (await file.exists()) await file.delete();
    }
    _say('Restored ${paymentCount(info.payments)}.');
    if (widget.restoreOnly && mounted) Navigator.pop(context, true);
  }

  Future<bool> _askRestore(BackupInfo info, int here) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) {
          final scheme = Theme.of(context).colorScheme;
          return AlertDialog(
            backgroundColor: scheme.surfaceContainer,
            title: const Text('Restore this backup?'),
            content: Text(
              'Backup: ${dateTimeLabel(info.madeAt.millisecondsSinceEpoch)}, ${paymentCount(info.payments)}.\n'
              'This phone: ${paymentCount(here)}.'
              '${here == 0 ? '' : '\n\nThe backup replaces everything on this phone. '
                        'You can go back to what is here now with "Undo the last restore".'}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(here == 0 ? 'Restore' : 'Replace'),
              ),
            ],
          );
        },
      ) ??
      false;

  Future<void> _undoRestore() async {
    final scheme = Theme.of(context).colorScheme;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: scheme.surfaceContainer,
        title: const Text('Undo the last restore?'),
        content: const Text(
          'Koban goes back to the data from before the restore. '
          'Payments that you added after it go away.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: scheme.error),
            child: const Text('Undo restore'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    await _try(() async {
      await _backups!.undoRestore();
      _say('Your data from before the restore is back.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final b = _backups!;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium!.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return ListenableBuilder(
      listenable: b,
      builder: (context, _) {
        VoidCallback? tap(Future<void> Function() action) =>
            b.busy ? null : () => unawaited(action());
        final restore = [
          KobanRow(
            title: 'Restore from Google Drive',
            subtitle: 'Pick one of your weekly backups',
            leading: const RowIcon(Icons.cloud_download),
            showChevron: true,
            onTap: tap(_restoreDrive),
          ),
          KobanRow(
            title: 'Restore from a file',
            subtitle: 'A .koban file that you saved',
            leading: const RowIcon(Icons.upload_file),
            showChevron: true,
            onTap: tap(_restoreFile),
          ),
        ];
        return SettingsPage(
          title: widget.restoreOnly ? 'Restore a backup' : 'Backup',
          children: [
            if (b.busy) ...[
              Semantics(
                liveRegion: true,
                child: Text('Working on it…', style: muted),
              ),
              const SizedBox(height: 8),
              const LinearProgressIndicator(),
              const SizedBox(height: 16),
            ],
            if (widget.restoreOnly)
              ListGroup(children: restore)
            else ...[
              if (b.problem case final problem?) ...[
                WarningRow(problem),
                const SizedBox(height: 16),
              ],
              const SectionHeading('Google Drive'),
              ListGroup(
                children: b.email == null
                    ? [
                        KobanRow(
                          title: 'Turn on weekly backup',
                          subtitle:
                              'Koban saves a copy to your own Google Drive every week. '
                              'It can see only its own files there.',
                          leading: const RowIcon(Icons.cloud_upload),
                          showChevron: true,
                          onTap: tap(_connect),
                        ),
                      ]
                    : [
                        KobanRow(
                          title: switch (b.lastAt) {
                            null => 'No backup yet',
                            final t =>
                              'Last backup ${dateTimeLabel(t.millisecondsSinceEpoch)}',
                          },
                          subtitle: b.lastAt == null
                              ? 'To ${b.email}, in the folder ${DriveBackups.folderName}'
                              : '${paymentCount(b.lastPayments)} · to ${b.email}, '
                                    'in the folder ${DriveBackups.folderName}',
                          leading: const RowIcon(Icons.cloud_done),
                        ),
                        KobanRow(
                          title: 'Back up now',
                          leading: const RowIcon(Icons.cloud_upload),
                          showChevron: true,
                          onTap: tap(
                            // Google can want a new sign-in: that needs a screen.
                            b.problem == null ? _backUpNow : _connect,
                          ),
                        ),
                        KobanRow(
                          title: 'Turn off weekly backup',
                          subtitle: 'The backups in Google Drive stay',
                          leading: const RowIcon(Icons.cloud_off),
                          onTap: tap(b.disconnect),
                        ),
                      ],
              ),
              const SizedBox(height: 24),
              const SectionHeading('Restore'),
              ListGroup(
                children: [
                  ...restore,
                  if (b.hasBeforeRestore)
                    KobanRow(
                      title: 'Undo the last restore',
                      subtitle: 'Go back to the data from before it',
                      leading: const RowIcon(Icons.undo),
                      showChevron: true,
                      onTap: tap(_undoRestore),
                    ),
                ],
              ),
              const SizedBox(height: 24),
              const SectionHeading('Save a file'),
              ListGroup(
                children: [
                  KobanRow(
                    title: 'Save a backup file',
                    subtitle:
                        'Everything in Koban, to restore later. No password.',
                    leading: const RowIcon(Icons.save_alt),
                    showChevron: true,
                    onTap: tap(_saveFile),
                  ),
                  KobanRow(
                    title: 'Export payments to a spreadsheet',
                    subtitle: 'A CSV file for Excel or Google Sheets. Koban cannot restore it.',
                    leading: const RowIcon(Icons.table_chart),
                    showChevron: true,
                    onTap: tap(_saveCsv),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            Text(
              'A backup has your payments, people, debts, trips, categories, settings and QR pictures. '
              'It has no sign-in, so sign in to Groups again on a new phone.',
              style: muted,
            ),
          ],
        );
      },
    );
  }
}
