import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icon_sizes.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/widgets/app_icon.dart';
import 'package:videomilla/widgets/pressable.dart';

/// A transparent tappable row: leading icon, label, optional value and chevron (blueprint F169). Pressing tints the
/// row. Use inside a card or on the page background.
class AppRow extends StatelessWidget {
  const AppRow({super.key, required this.label, this.leading, this.value, this.onTap, this.chevron = true, this.destructive = false});

  final String label;
  final AppIconAlias? leading;
  final String? value;
  final VoidCallback? onTap;
  final bool chevron;

  /// Draws the label and icon in the error colour (delete, sign out).
  final bool destructive;

  /// The most of the screen's width a value may take.
  static const double _valueShare = 0.38;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final tone = destructive ? t.colors.error : t.colors.textPrimary;
    return Pressable(
      label: value == null ? label : '$label, $value',
      onTap: onTap,
      style: PressStyle.tint,
      focusRadius: t.radii.tile,
      builder: (context, pressed) => Container(
        constraints: BoxConstraints(minHeight: t.space.minTarget + t.space.s8),
        padding: EdgeInsetsDirectional.symmetric(horizontal: t.space.s4, vertical: t.space.s8),
        decoration: BoxDecoration(color: pressed ? t.colors.bgTertiary : null, borderRadius: BorderRadius.circular(t.radii.tile)),
        child: Row(
          children: <Widget>[
            if (leading != null) ...<Widget>[
              AppIconTile(leading!, color: destructive ? t.colors.error : null),
              SizedBox(width: t.space.s16),
            ],
            Expanded(child: Text(label, style: t.text.title2.copyWith(color: tone, fontWeight: FontWeight.w600))),
            if (value != null) ...<Widget>[
              SizedBox(width: t.space.s8),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * _valueShare),
                child: Text(value!, style: t.text.callout, textAlign: TextAlign.end),
              ),
            ],
            if (chevron && onTap != null) ...<Widget>[SizedBox(width: t.space.s8), AppIcon(AppIconAlias.chevron, size: AppIconSizes.rowTrailing, color: t.colors.textTertiary)],
          ],
        ),
      ),
    );
  }
}
