import 'package:flutter/widgets.dart';
import 'package:videomilla/core/models/clip.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_chip.dart';

/// The state of a shot or a clip as a chip (blueprint F185): a status colour, an icon and a word, so the state is
/// never colour alone.
class StatusChip extends StatelessWidget {
  const StatusChip.shot(ShotState this.shotState, {super.key}) : clipState = null;

  const StatusChip.clip(ClipState this.clipState, {super.key}) : shotState = null;

  final ShotState? shotState;
  final ClipState? clipState;

  /// The words for a shot state.
  static String shotLabel(AppLocalizations l, ShotState s) {
    switch (s) {
      case ShotState.pending:
        return l.shotStatusPending;
      case ShotState.reserved:
        return l.shotStatusReserved;
      case ShotState.generating:
        return l.shotStatusGenerating;
      case ShotState.ready:
        return l.shotStatusReady;
      case ShotState.approved:
        return l.shotStatusApproved;
      case ShotState.failedRetriable:
        return l.shotStatusFailedRetriable;
      case ShotState.failedTerminal:
        return l.shotStatusFailedTerminal;
    }
  }

  static String clipLabel(AppLocalizations l, ClipState s) {
    switch (s) {
      case ClipState.queued:
        return l.clipStatusQueued;
      case ClipState.running:
        return l.clipStatusRunning;
      case ClipState.ready:
        return l.clipStatusReady;
      case ClipState.kept:
        return l.clipStatusKept;
      case ClipState.rejected:
        return l.clipStatusRejected;
      case ClipState.failedRetriable:
        return l.clipStatusFailedRetriable;
      case ClipState.failedTerminal:
        return l.clipStatusFailedTerminal;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    final c = t.colors;
    final ShotState? s = shotState;
    if (s != null) {
      switch (s) {
        case ShotState.pending:
        case ShotState.reserved:
          return AppChip(label: shotLabel(l, s), icon: AppIconAlias.clock, color: c.statusPending);
        case ShotState.generating:
          return AppChip(label: shotLabel(l, s), icon: AppIconAlias.regenerate, color: c.statusGenerating);
        case ShotState.ready:
          return AppChip(label: shotLabel(l, s), icon: AppIconAlias.check, color: c.statusReady);
        case ShotState.approved:
          return AppChip(label: shotLabel(l, s), icon: AppIconAlias.approve, color: c.statusApproved);
        case ShotState.failedRetriable:
          return AppChip(label: shotLabel(l, s), icon: AppIconAlias.retry, color: c.statusFailed);
        case ShotState.failedTerminal:
          return AppChip(label: shotLabel(l, s), icon: AppIconAlias.alert, color: c.statusFailed);
      }
    }
    final k = clipState!;
    switch (k) {
      case ClipState.queued:
        return AppChip(label: clipLabel(l, k), icon: AppIconAlias.clock, color: c.statusPending);
      case ClipState.running:
        return AppChip(label: clipLabel(l, k), icon: AppIconAlias.regenerate, color: c.statusGenerating);
      case ClipState.ready:
        return AppChip(label: clipLabel(l, k), icon: AppIconAlias.check, color: c.statusReady);
      case ClipState.kept:
        return AppChip(label: clipLabel(l, k), icon: AppIconAlias.approve, color: c.statusApproved);
      case ClipState.rejected:
        return AppChip(label: clipLabel(l, k), icon: AppIconAlias.close, color: c.statusPending);
      case ClipState.failedRetriable:
        return AppChip(label: clipLabel(l, k), icon: AppIconAlias.retry, color: c.statusFailed);
      case ClipState.failedTerminal:
        return AppChip(label: clipLabel(l, k), icon: AppIconAlias.alert, color: c.statusFailed);
    }
  }
}
