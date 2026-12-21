import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icon_sizes.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/widgets/pressable.dart';

/// One Phosphor Bold glyph from the alias file (blueprint F167). Directional glyphs (back, chevron) mirror in
/// right-to-left layouts. Without a [semanticLabel] the icon is decoration and is not read aloud.
class AppIcon extends StatelessWidget {
  const AppIcon(this.alias, {super.key, this.size = AppIconSizes.rowLeading, this.color, this.semanticLabel});

  final AppIconAlias alias;
  final double size;
  final Color? color;
  final String? semanticLabel;

  /// Whether [alias] must be flipped in [direction].
  static bool mirrors(AppIconAlias alias, TextDirection direction) => direction == TextDirection.rtl && AppIcons.isDirectional(alias);

  @override
  Widget build(BuildContext context) {
    final data = AppIcons.of(alias);
    final icon = Icon(
      data,
      size: size,
      color: color ?? AppTheme.of(context).colors.textPrimary,
      semanticLabel: semanticLabel,
    );
    // A glyph that already mirrors itself in right-to-left (`matchTextDirection`) must not be flipped a second time.
    final flip = mirrors(alias, Directionality.of(context)) && !data.matchTextDirection;
    return flip ? Transform.flip(flipX: true, child: icon) : icon;
  }
}

/// An icon on a soft rounded tile: the way a row, card or empty state shows its leading icon.
class AppIconTile extends StatelessWidget {
  const AppIconTile(this.alias, {super.key, this.box = AppIconSizes.container, this.iconSize = AppIconSizes.rowLeading, this.color, this.background});

  final AppIconAlias alias;
  final double box;
  final double iconSize;
  final Color? color;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Container(
      width: box,
      height: box,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: background ?? t.colors.bgTertiary, borderRadius: BorderRadius.circular(t.radii.tile)),
      child: AppIcon(alias, size: iconSize, color: color ?? t.colors.accent),
    );
  }
}

/// A round 40 by 40 icon button inside a 48 by 48 target: the actions in the navigation bar. [label] is required
/// because an icon alone says nothing to a screen reader.
class AppIconButton extends StatelessWidget {
  const AppIconButton({super.key, required this.icon, required this.label, this.onTap});

  final AppIconAlias icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Pressable(
      label: label,
      onTap: onTap,
      focusRadius: t.radii.chip,
      builder: (context, _) => Center(
        child: Container(
          width: AppIconSizes.container,
          height: AppIconSizes.container,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: t.colors.bgTertiary, shape: BoxShape.circle),
          child: AppIcon(icon, size: AppIconSizes.nav * 0.75, color: onTap == null ? t.colors.textTertiary : t.colors.textPrimary),
        ),
      ),
    );
  }
}
