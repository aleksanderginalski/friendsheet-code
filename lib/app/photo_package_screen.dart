import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../backup/background.dart';
import '../data/database.dart';
import '../packages/photo_package.dart';
import '../packages/photo_package_loader.dart';
import 'bar_title.dart';
import 'lip_button.dart';
import 'photo_section.dart';
import 'polish.dart';
import 'theme.dart';
import 'warning_box.dart';

/// "Paczka zdjęć" (ISSUE-018; vault 05_DESIGN/paczka-z-komputera.md #K2–#K6): what came from the computer, before any of
/// it gets into the journal. "Dodaj…" writes all of it at once and goes back with what "Cofnij" needs; going back
/// writes nothing.
class PhotoPackageScreen extends StatefulWidget {
  const PhotoPackageScreen({
    super.key,
    required this.database,
    required this.mediaDir,
    required this.package,
    required this.lock,
    this.warnAboutImport = false,
  });

  final FriendsheetDatabase database;
  final Directory mediaDir;
  final OpenedPhotoPackage package;

  /// The data lock the backup holds too.
  final DataLock lock;

  /// #K4: the app still remembers an import from the first version.
  final bool warnAboutImport;

  @override
  State<PhotoPackageScreen> createState() => _PhotoPackageScreenState();
}

class _PhotoPackageScreenState extends State<PhotoPackageScreen> {
  late final Future<PhotoPackagePlan> _plan = planPhotoPackage(
    widget.database,
    widget.package.photos,
  );
  bool _adding = false;
  String? _problem;

  Future<void> _add() async {
    if (_adding) return;
    setState(() {
      _adding = true;
      _problem = null;
    });
    final NavigatorState navigator = Navigator.of(context);
    String problem = dataBusyMessage;
    try {
      if (await widget.lock.tryAcquire()) {
        try {
          final PackageAddition added = await addPhotoPackage(
            widget.database,
            widget.mediaDir,
            widget.package,
          );
          if (navigator.mounted) navigator.pop(added);
          return;
        } finally {
          await widget.lock.release();
        }
      }
    } on Object {
      // The transaction rolled back: nothing was added, and the package can be loaded again.
      problem =
          'Nie udało się dodać zdjęć, dziennik jest taki, jaki był. Spróbuj jeszcze raz.';
    }
    if (!mounted) return;
    setState(() {
      _adding = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // No way back while it writes, so "Cofnij" is never lost.
      canPop: !_adding,
      child: FutureBuilder<PhotoPackagePlan>(
        future: _plan,
        builder: (context, snapshot) {
          final PhotoPackagePlan? plan = snapshot.data;
          return Scaffold(
            appBar: AppBar(
              title: const BarTitle('Paczka zdjęć'),
              leading: _adding
                  ? const IconButton(onPressed: null, icon: BackButtonIcon())
                  : null,
            ),
            body: plan == null
                ? snapshot.hasError
                      ? const _Line(
                          'Nie udało się odczytać dziennika. Wróć i\u00a0spróbuj jeszcze raz.',
                          error: true,
                        )
                      : const Center(child: CircularProgressIndicator())
                : _content(context, plan),
            bottomNavigationBar: plan == null ? null : _bottom(context, plan),
          );
        },
      ),
    );
  }

  Widget _content(BuildContext context, PhotoPackagePlan plan) {
    final List<PackageMeeting> meetings = plan.meetings;
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 16),
      itemCount: meetings.length + 1,
      itemBuilder: (context, index) => index == 0
          ? _head(context, plan)
          : _MeetingPhotos(meetings[index - 1], widget.package),
    );
  }

  /// #K3, #K4
  Widget _head(BuildContext context, PhotoPackagePlan plan) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        screenHeadline(context, packageHeadline(plan)),
        for (final String line in packageLines(plan))
          Text(
            line,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: FriendsheetPalette.of(context).textMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
        if (widget.warnAboutImport && plan.meetings.isNotEmpty)
          const WarningBox([
            'jeśli będziesz jeszcze wczytywać kopię ze starej aplikacji, zrób to najpierw. Po dodaniu zdjęć '
                'aplikacja odmówi jej wczytania.',
          ]),
      ],
    ),
  );

  /// #K6, always in reach.
  Widget _bottom(BuildContext context, PhotoPackagePlan plan) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final ThemeData theme = Theme.of(context);
    final int n = plan.photoCount;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_problem != null)
                  Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        _problem!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                if (_adding)
                  SizedBox(
                    height: 52,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 3),
                        ),
                        const SizedBox(width: 16),
                        Text(
                          'Dodaję zdjęcia…',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: p.textMuted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (n > 0)
                  LipButton.filled(
                    label:
                        'Dodaj $n\u00a0${plural(n, 'zdjęcie', 'zdjęcia', 'zdjęć')}',
                    onPressed: () => unawaited(_add()),
                  )
                else
                  LipButton.outlined(
                    label: 'Wróć',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// #K3
String packageHeadline(PhotoPackagePlan plan) {
  final int n = plan.photoCount;
  if (n > 0) {
    final int m = plan.meetings.length;
    return '$n\u00a0${plural(n, 'zdjęcie', 'zdjęcia', 'zdjęć')} do\u00a0$m\u00a0${m == 1 ? 'spotkania' : 'spotkań'}';
  }
  if (plan.already > 0 && plan.withoutMeeting > 0) {
    return 'Nie ma nowych zdjęć do\u00a0dodania.';
  }
  return plan.already > 0
      ? 'Wszystkie zdjęcia z\u00a0tej paczki są już w\u00a0dzienniku.'
      : 'Żadne spotkanie z\u00a0tej paczki nie jest w\u00a0dzienniku.';
}

/// Under #K3: what the package holds besides.
List<String> packageLines(PhotoPackagePlan plan) {
  String photos(int n) => '$n\u00a0${plural(n, 'zdjęcie', 'zdjęcia', 'zdjęć')}';
  final int already = plan.already, without = plan.withoutMeeting;
  return [
    if (already > 0 && (plan.photoCount > 0 || without > 0))
      '${photos(already)} już ${plural(already, 'jest', 'są', 'jest')} w\u00a0dzienniku.',
    if (without > 0 && plan.photoCount == 0 && already > 0)
      '${photos(without)} ${plural(without, 'pominięte', 'pominięte', 'pominiętych')}: '
          '${without == 1 ? 'jego spotkania' : 'ich spotkań'} nie ma w\u00a0dzienniku.',
    if (without > 0 && plan.photoCount > 0)
      '${photos(without)} bez spotkania w\u00a0dzienniku — ${plural(without, 'zostanie pominięte', 'zostaną pominięte', 'zostanie pominiętych')}.',
  ];
}

/// #K5
class _MeetingPhotos extends StatelessWidget {
  const _MeetingPhotos(this.meeting, this.package);

  final PackageMeeting meeting;
  final OpenedPhotoPackage package;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final int n = meeting.photos.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  meeting.name.trim(),
                  style: text.titleMedium?.copyWith(color: p.text),
                ),
                Text(
                  '${meeting.day} · $n\u00a0${plural(n, 'zdjęcie', 'zdjęcia', 'zdjęć')}',
                  style: text.bodyMedium?.copyWith(
                    color: p.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (int i = 0; i < n; i++)
                PhotoThumbnail(
                  file: package.fileOf(meeting.photos[i]),
                  size: 72,
                  label: 'Zdjęcie ${i + 1} z\u00a0$n',
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.text, {this.error = false});

  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
        color: error
            ? Theme.of(context).colorScheme.error
            : FriendsheetPalette.of(context).textMuted,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
