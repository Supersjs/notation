/// Says that a job is done while its checklist is not in front of the person: a small line at the bottom, over whatever is open, until it
/// is closed or opened. One at a time, the newest. Only the line itself takes taps and the pen.
library;

import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:material_symbols_icons/symbols.dart';

import '../jobs/job.dart';
import '../l10n/language.dart';
import '../l10n/text.dart';
import '../style/job_colors.dart';
import '../style/paper_tokens.dart';
import 'job_card.dart';
import 'job_desk.dart';
import 'made_open.dart';

class JobNotices {
  final JobDesk desk;

  /// Where the dialog of "Open" is shown from, and whose overlay the line is put in.
  final BuildContext Function() context;

  JobNotices({required this.desk, required this.context}) {
    _finished = desk.runner.onFinished.listen((job) => _show(job.id));
  }

  late final StreamSubscription<StudyJob> _finished;
  OverlayEntry? _entry;

  void dispose() {
    _finished.cancel();
    close();
  }

  void close() {
    _entry?.remove();
    _entry?.dispose();
    _entry = null;
  }

  void _show(String id) {
    final at = context();
    if (!at.mounted || JobCard.onScreen(id)) return;
    close();
    final overlay = Overlay.of(at, rootOverlay: true);
    overlay.insert(_entry = OverlayEntry(
      builder: (context) => JobNotice(desk: desk, jobId: id, onClose: close, onOpen: () {
        close();
        unawaited(_open(id));
      }),
    ));
  }

  /// The checklist over what is open, so that the person stays where they are.
  Future<void> _open(String id) async {
    final at = context();
    if (!at.mounted) return;
    Widget card(BuildContext context) => SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: JobCard(
            runner: desk.runner,
            jobId: id,
            sends: desk.sends,
            names: (ids) async => (await desk.titles(ids)).values.toList(),
            locks: desk.lockChanges,
            onOpen: (made, step) => unawaited(openMade(context, desk, made, jobId: id, step: step, openNote: desk.openNote == null
                ? null
                : (note, page) {
                    Navigator.pop(context);
                    desk.openNote!(note, page);
                  })),
          ),
        );
    if (MediaQuery.sizeOf(at).width < 600) {
      await showModalBottomSheet<void>(context: at, isScrollControlled: true, useSafeArea: true, showDragHandle: true, builder: card);
    } else {
      await showDialog<void>(
        context: at,
        builder: (context) => Dialog(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460, maxHeight: 720), child: card(context))),
      );
    }
  }
}

class JobNotice extends StatelessWidget {
  final JobDesk desk;
  final String jobId;
  final VoidCallback onOpen;
  final VoidCallback onClose;

  const JobNotice({super.key, required this.desk, required this.jobId, required this.onOpen, required this.onClose});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: desk.runner,
        builder: (context, _) {
          // (read as it is now: a note locked since has taken its words out of the job)
          final job = desk.runner.job(jobId);
          if (job == null) return const SizedBox.shrink();
          final theme = Theme.of(context);
          final scheme = theme.colorScheme;
          final media = MediaQuery.of(context);
          final failed = job.steps.where((s) => s.state == JobStepState.failed).length;
          final made = job.steps.where((s) => s.made != null && s.state == JobStepState.done).length;
          final title = failed > 0 ? trCount(failed, '{n} step failed.', '{n} steps failed.') : tr('Ready: {name}', {'name': jobName(job)});
          final line = [
            if (failed > 0) jobName(job) else trCount(made, '{n} thing made.', '{n} things made.'),
            if (job.steps.any((s) => s.state == JobStepState.needsApproval)) tr('The study sessions wait for you.'),
          ].join(' ');
          return Positioned(
            left: 12 + media.padding.left,
            right: 12 + media.padding.right,
            // (above the bars at the bottom of the editor and of a phone, and above the keyboard)
            bottom: 72 + media.padding.bottom + media.viewInsets.bottom,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 480, maxHeight: media.size.height / 2),
                child: Semantics(
                  container: true,
                  liveRegion: true,
                  child: Material(
                    key: const ValueKey('job-notice'),
                    color: scheme.surface,
                    shape: RoundedRectangleBorder(side: BorderSide(color: scheme.outline), borderRadius: BorderRadius.circular(Paper.radiusPage)),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 4, 6),
                      child: SingleChildScrollView(
                        child: Row(children: [
                          Icon(failed > 0 ? Symbols.error : Symbols.check_circle, size: 20, color: failed > 0 ? scheme.error : doneColor(context)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
                              Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text.verbatim(title, style: theme.textTheme.bodyMedium),
                                Text.verbatim(line, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                              ]),
                              jobAction(tr('Open'), onOpen, key: const ValueKey('job-notice-open')),
                            ]),
                          ),
                          IconButton(key: const ValueKey('job-notice-close'), tooltip: tr('Close'), icon: const Icon(Symbols.close, size: 20), onPressed: onClose),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
}
