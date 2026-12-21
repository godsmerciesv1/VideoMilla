import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_sheet.dart';
import 'package:videomilla/widgets/primary_button.dart';

/// A yes or no question in the sheet style (blueprint F179): delete a project, delete server data, unlink a device.
/// Returns true only when the person confirms. Closing the sheet any other way answers false. [destructive] paints
/// the confirm button in the error colour.
Future<bool> showAppConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  String? cancelLabel,
  bool destructive = false,
}) async {
  final answer = await showAppSheet<bool>(
    context,
    semanticLabel: title,
    builder: (context) {
      final t = AppTheme.of(context);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Semantics(header: true, child: Text(title, style: t.text.title1)),
          SizedBox(height: t.space.s8),
          Text(message, style: t.text.callout),
          SizedBox(height: t.space.s24),
          PrimaryButton(label: confirmLabel, tone: destructive ? ButtonTone.destructive : ButtonTone.accent, onPressed: () => Navigator.of(context).pop(true)),
          SizedBox(height: t.space.s8),
          SecondaryButton(label: cancelLabel ?? AppLocalizations.of(context).actionCancel, onPressed: () => Navigator.of(context).pop(false)),
        ],
      );
    },
  );
  return answer ?? false;
}
