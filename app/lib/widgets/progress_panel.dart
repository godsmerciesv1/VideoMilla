import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/loading_indicator.dart';
import 'package:videomilla/widgets/primary_button.dart';

/// Shots done out of the total, the current step and a Cancel (blueprint F188).
class ProgressPanel extends StatelessWidget {
  const ProgressPanel({super.key, required this.done, required this.total, this.step, this.onCancel});

  final int done;
  final int total;

  /// What is happening now, in words.
  final String? step;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    final text = l.progressShots(done, total);
    return Container(
      padding: EdgeInsetsDirectional.all(t.space.s16),
      decoration: BoxDecoration(color: t.colors.bgSecondary, borderRadius: BorderRadius.circular(t.radii.card), border: Border.all(color: t.colors.borderSubtle, width: hairline(context))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Semantics(liveRegion: true, child: Text(text, style: t.text.title2)),
          if (step != null) ...<Widget>[SizedBox(height: t.space.s4), Text(step!, style: t.text.callout)],
          SizedBox(height: t.space.s16),
          AppProgressBar(value: total == 0 ? null : done / total, semanticLabel: text),
          if (onCancel != null) ...<Widget>[SizedBox(height: t.space.s16), SecondaryButton(label: l.actionCancel, onPressed: onCancel)],
        ],
      ),
    );
  }
}
