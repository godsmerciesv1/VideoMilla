import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/style_preset.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/widgets/app_chip.dart';
import 'package:videomilla/widgets/pressable.dart';

/// One style (blueprint F202): name, palette, whether children may appear, and its anchor picture.
class StylePickerTile extends StatelessWidget {
  const StylePickerTile({super.key, required this.preset, required this.selected, required this.onTap, this.anchor});

  final StylePreset preset;
  final bool selected;
  final VoidCallback onTap;
  final ImageProvider? anchor;

  static const double _preview = 64;
  static const double _swatch = 16;

  /// `#RRGGBB` from the style data; anything else is skipped.
  static Color? swatch(String hex) {
    final v = hex.length == 7 && hex.startsWith('#') ? int.tryParse(hex.substring(1), radix: 16) : null;
    return v == null ? null : Color.fromARGB(255, (v >> 16) & 255, (v >> 8) & 255, v & 255);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    final rule = !preset.peopleAllowed ? l.styleNoPeople : (preset.allowsMinors ? l.styleChildren : null);
    final image = anchor;
    return Pressable(
      label: rule == null ? preset.name : '${preset.name}, $rule',
      selected: selected,
      onTap: onTap,
      builder: (context, pressed) => Container(
        padding: EdgeInsetsDirectional.all(t.space.s16),
        decoration: BoxDecoration(
          color: t.colors.bgSecondary,
          borderRadius: BorderRadius.circular(t.radii.card),
          border: Border.all(color: selected ? t.colors.accent : t.colors.borderSubtle, width: selected ? 2 : 1),
        ),
        child: Row(
          children: <Widget>[
            ClipRRect(
              borderRadius: BorderRadius.circular(t.radii.tile),
              child: SizedBox(
                width: _preview,
                height: _preview,
                child: ColoredBox(
                  color: t.colors.bgTertiary,
                  child: image == null ? null : Image(image: image, fit: BoxFit.cover, errorBuilder: (context, error, stack) => const SizedBox.shrink()),
                ),
              ),
            ),
            SizedBox(width: t.space.s16),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(preset.name, style: t.text.title2),
                  SizedBox(height: t.space.s4),
                  Wrap(
                    spacing: t.space.s4,
                    children: <Widget>[
                      for (final color in preset.palette.map(swatch).whereType<Color>())
                        DecoratedBox(decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: t.colors.borderSubtle)), child: const SizedBox(width: _swatch, height: _swatch)),
                    ],
                  ),
                  if (rule != null) ...<Widget>[SizedBox(height: t.space.s4), AppChip(label: rule, icon: preset.peopleAllowed ? AppIconAlias.check : AppIconAlias.info)],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
