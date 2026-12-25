import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_dialog.dart';

/// The warning shown every time someone adds a reference picture (decision D-229). True only on Accept; closing the
/// sheet any other way is Stop.
Future<bool> showReferenceRights(BuildContext context) {
  final l = AppLocalizations.of(context);
  return showAppConfirm(context, title: l.refRightsTitle, message: l.refRightsBody, confirmLabel: l.refRightsAccept, cancelLabel: l.refRightsStop);
}
