import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/colors.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/widgets/app_icon.dart';

enum ChipTone { neutral, accent, success, warning, error }

/// A small labelled pill for status and metadata (blueprint F170). Status is never colour alone: pass an icon.
class AppChip extends StatelessWidget {
  const AppChip({super.key, required this.label, this.icon, this.tone = ChipTone.neutral, this.color});

  final String label;
  final AppIconAlias? icon;
  final ChipTone tone;

  /// Draws the chip in this colour instead of the tone's (the status colours).
  final Color? color;

  static const double _tintAlpha = 0.12;
  static const double _iconSize = 14;

  static Color foreground(AppColors c, ChipTone tone) {
    switch (tone) {
      case ChipTone.neutral:
        return c.textSecondary;
      case ChipTone.accent:
        return c.accent;
      case ChipTone.success:
        return c.success;
      case ChipTone.warning:
        return c.warning;
      case ChipTone.error:
        return c.error;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final fg = color ?? foreground(t.colors, tone);
    final bg = (tone == ChipTone.neutral && color == null) ? t.colors.bgTertiary : Color.alphaBlend(fg.withValues(alpha: _tintAlpha), t.colors.bgSecondary);
    return Container(
      padding: EdgeInsetsDirectional.symmetric(horizontal: t.space.s8 + t.space.s2, vertical: t.space.s4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(t.radii.chip)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[AppIcon(icon!, size: _iconSize, color: fg), SizedBox(width: t.space.s4)],
          Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.text.footnote.copyWith(color: fg, fontWeight: FontWeight.w600))),
        ],
      ),
    );
  }
}
