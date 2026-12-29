import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icon_sizes.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/widgets/app_icon.dart';
import 'package:videomilla/widgets/pressable.dart';

/// The one card (blueprint F168): a secondary fill, a hairline border and a rounded corner. It is either a row
/// (leading icon, label, value, chevron) or holds any [child]. It fades to 0.7 when pressed. No ripple, no elevation.
class AppCard extends StatelessWidget {
  const AppCard({super.key, required this.label, this.leading, this.value, this.onTap, this.chevron = false, this.child, this.highlighted = false});

  /// Also the spoken label.
  final String label;
  final AppIconAlias? leading;
  final String? value;
  final VoidCallback? onTap;
  final bool chevron;

  /// Replaces the label, value and icon row with custom content.
  final Widget? child;

  /// Draws an accent border (the pack that covers a shortfall).
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final body = Container(
      constraints: BoxConstraints(minHeight: t.space.minTarget),
      padding: EdgeInsetsDirectional.all(t.space.s16),
      decoration: BoxDecoration(
        color: t.colors.bgSecondary,
        borderRadius: BorderRadius.circular(t.radii.card),
        border: Border.all(color: highlighted ? t.colors.accent : t.colors.borderSubtle, width: highlighted ? 2 : hairline(context)),
      ),
      child: child ?? _row(t),
    );
    if (onTap == null) {
      return child == null ? Semantics(container: true, label: value == null ? label : '$label, $value', child: ExcludeSemantics(child: body)) : body;
    }
    return Pressable(label: value == null ? label : '$label, $value', onTap: onTap, focusRadius: t.radii.card, constrain: false, builder: (context, _) => body);
  }

  Widget _row(AppTheme t) {
    return Row(
      children: <Widget>[
        if (leading != null) ...<Widget>[AppIconTile(leading!), SizedBox(width: t.space.s16)],
        // The second line sits under the title, so long text wraps instead of running off the screen.
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(label, style: t.text.title2),
              if (value != null) Text(value!, style: t.text.callout),
            ],
          ),
        ),
        if (chevron) ...<Widget>[SizedBox(width: t.space.s8), AppIcon(AppIconAlias.chevron, size: AppIconSizes.rowTrailing, color: t.colors.textTertiary)],
      ],
    );
  }
}
