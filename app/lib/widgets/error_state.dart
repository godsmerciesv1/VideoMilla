import 'package:flutter/widgets.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/errors/error_taxonomy.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icon_sizes.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_icon.dart';
import 'package:videomilla/widgets/empty_state.dart' show CenteredScroll;
import 'package:videomilla/widgets/pressable.dart';
import 'package:videomilla/widgets/primary_button.dart';

/// The words for an error, by the key the error carries. Anything unknown gets the general message.
String errorMessage(AppLocalizations l, AppError e) {
  switch (e.messageKey) {
    case 'errorOffline':
      return l.errorOffline;
    case 'errorBusy':
      return l.errorBusy;
    case 'errorModeration':
      return l.errorModeration;
    case 'errorCredits':
      return l.errorCredits;
    case 'errorInvalidOutput':
      return l.errorInvalidOutput;
    case 'errorClipFailed':
      return l.errorClipFailed;
    case 'errorLipSyncFailed':
      return l.errorLipSyncFailed;
    case 'errorRenderFailed':
      return l.errorRenderFailed;
    case 'errorStorageFull':
      return l.errorStorageFull;
    case 'errorPersistence':
      return l.errorPersistence;
    case 'errorCorrupt':
      return l.errorCorrupt;
    case 'errorBadCode':
      return l.errorBadCode;
    case 'errorSession':
      return l.errorSession;
    case 'errorUnsupportedBrowser':
      return l.errorUnsupportedBrowser;
    default:
      return l.errorGenericBody;
  }
}

AppIconAlias _iconFor(AppError e) {
  switch (e.kind) {
    case ErrorKind.offline:
      return AppIconAlias.offline;
    case ErrorKind.render:
    case ErrorKind.corrupt:
    case ErrorKind.storage:
    case ErrorKind.browser:
      return AppIconAlias.alert;
    case ErrorKind.busy:
    case ErrorKind.moderation:
    case ErrorKind.credits:
    case ErrorKind.invalidOutput:
    case ErrorKind.clip:
    case ErrorKind.lipSync:
    case ErrorKind.persistence:
    case ErrorKind.badCode:
    case ErrorKind.session:
      return AppIconAlias.warning;
  }
}

/// Shows an [AppError] the way the error table in the blueprint says (blueprint F174): a banner for the small,
/// recoverable ones, a card for the ones that need a decision, and a full page for the ones that end an action. A
/// silent retry shows nothing. A Retry button appears when [onRetry] is given, and Report when [onReport] is.
class ErrorState extends StatelessWidget {
  const ErrorState({super.key, required this.error, this.onRetry, this.onReport});

  final AppError error;
  final VoidCallback? onRetry;
  final VoidCallback? onReport;

  @override
  Widget build(BuildContext context) {
    final treatment = treatmentFor(error);
    if (treatment == Treatment.silentRetry) return const SizedBox.shrink();
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    final message = errorMessage(l, error);
    if (treatment == Treatment.banner) {
      return Semantics(
        liveRegion: true,
        container: true,
        child: Container(
          padding: EdgeInsetsDirectional.all(t.space.s16),
          decoration: BoxDecoration(
            color: t.colors.bgSecondary,
            borderRadius: BorderRadius.circular(t.radii.card),
            border: Border.all(color: t.colors.borderSubtle, width: hairline(context)),
          ),
          child: Row(
            children: <Widget>[
              AppIcon(_iconFor(error), size: AppIconSizes.nav, color: error.userCaused ? t.colors.warning : t.colors.error),
              SizedBox(width: t.space.s16),
              Expanded(child: Text(message, style: t.text.callout.copyWith(color: t.colors.textPrimary))),
              if (onRetry != null) ...<Widget>[
                SizedBox(width: t.space.s8),
                Pressable(
                  label: l.actionRetry,
                  onTap: onRetry,
                  focusRadius: t.radii.chip,
                  builder: (context, _) => Center(
                    child: Padding(padding: EdgeInsetsDirectional.symmetric(horizontal: t.space.s8), child: Text(l.actionRetry, style: t.text.callout.copyWith(color: t.colors.accent, fontWeight: FontWeight.w700))),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        AppIconTile(_iconFor(error), box: t.space.s64 + t.space.s8, iconSize: AppIconSizes.hero, color: error.userCaused ? t.colors.warning : t.colors.error),
        SizedBox(height: t.space.s16),
        Semantics(header: true, child: Text(l.errorGenericTitle, textAlign: TextAlign.center, style: t.text.title1)),
        SizedBox(height: t.space.s8),
        Text(message, textAlign: TextAlign.center, style: t.text.callout),
        if (onRetry != null || onReport != null) SizedBox(height: t.space.s24),
        if (onRetry != null) PrimaryButton(label: l.actionRetry, icon: AppIconAlias.retry, onPressed: onRetry),
        if (onRetry != null && onReport != null) SizedBox(height: t.space.s8),
        if (onReport != null) SecondaryButton(label: l.actionReport, icon: AppIconAlias.report, onPressed: onReport),
      ],
    );
    final padded = Padding(padding: EdgeInsetsDirectional.all(t.space.s32), child: ConstrainedBox(constraints: BoxConstraints(maxWidth: t.space.sheetMaxWidth), child: body));
    return treatment == Treatment.screen ? CenteredScroll(child: padded) : padded;
  }
}
