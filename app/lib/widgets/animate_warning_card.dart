import 'package:flutter/widgets.dart';
import 'package:videomilla/core/logic/animation_planner.dart';
import 'package:videomilla/core/models/motion_plan.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_icon.dart';
import 'package:videomilla/widgets/app_switch.dart';
import 'package:videomilla/widgets/primary_button.dart';

/// The graded warning under the slider (blueprint F200). Green says the video will look complete; amber lists what
/// heavier use means; red lists it all and needs a deliberate confirmation, with a second tick for "every shot".
/// Each zone has an icon and a title, so colour is never the only signal.
class AnimateWarningCard extends StatelessWidget {
  const AnimateWarningCard({
    super.key,
    required this.plan,
    required this.confirmedHigh,
    required this.allChecked,
    required this.onConfirm,
    required this.onAllChanged,
  });

  final MotionPlan plan;
  final bool confirmedHigh;
  final bool allChecked;
  final VoidCallback onConfirm;
  final ValueChanged<bool> onAllChanged;

  static String _warning(AppLocalizations l, String key) => switch (key) {
        WarnKey.extraCost => l.warnExtraCost,
        WarnKey.waiting => l.warnWaiting,
        WarnKey.drift => l.warnDrift,
        WarnKey.refundOnFail => l.warnRefundOnFail,
        WarnKey.slowerRender => l.warnSlowerRender,
        WarnKey.busy => l.warnBusy,
        WarnKey.tryRecommended => l.warnTryRecommended,
        _ => '',
      };

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    final (AppIconAlias icon, Color color, String title) = switch (plan.zone) {
      AnimationZone.green => (AppIconAlias.check, t.colors.success, l.zoneGreenTitle),
      AnimationZone.amber => (AppIconAlias.warning, t.colors.warning, l.zoneAmberTitle),
      AnimationZone.red => (AppIconAlias.alert, t.colors.error, l.zoneRedTitle),
    };
    final keys = plan.zone == AnimationZone.green ? const <String>[] : warningKeys(plan.zone);
    final ready = !plan.needsConfirmAll || allChecked;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: EdgeInsetsDirectional.all(t.space.s16),
        decoration: BoxDecoration(
          color: t.colors.bgSecondary,
          borderRadius: BorderRadius.circular(t.radii.card),
          border: Border.all(color: color),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(children: <Widget>[
              AppIcon(icon, color: color),
              SizedBox(width: t.space.s8),
              Expanded(child: Text(title, style: t.text.title2)),
            ]),
            for (final key in keys)
              Padding(padding: EdgeInsetsDirectional.only(top: t.space.s8), child: Text(_warning(l, key), style: t.text.callout)),
            if (plan.zone == AnimationZone.red) ...<Widget>[
              if (plan.needsConfirmAll) ...<Widget>[
                SizedBox(height: t.space.s16),
                Row(children: <Widget>[
                  Expanded(child: Text(l.animateAllCheck, style: t.text.title2)),
                  AppSwitch(value: allChecked, onChanged: onAllChanged, label: l.animateAllCheck),
                ]),
              ],
              SizedBox(height: t.space.s16),
              PrimaryButton(
                label: confirmedHigh ? l.animateConfirmed : l.animateConfirm(plan.k, plan.credits),
                icon: confirmedHigh ? AppIconAlias.check : null,
                onPressed: (!confirmedHigh && ready) ? onConfirm : null,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
