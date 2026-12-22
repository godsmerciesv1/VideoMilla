import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/widgets/app_icon.dart';
import 'package:videomilla/widgets/pressable.dart';

@immutable
class Segment<T> {
  const Segment({required this.value, required this.label, this.icon});

  final T value;
  final String label;
  final AppIconAlias? icon;
}

/// Two to four segments with a filled selection (blueprint F181): aspect ratio, caption style, voice tier, theme.
/// Every segment is a 48 point target.
class SegmentedControl<T> extends StatelessWidget {
  const SegmentedControl({super.key, required this.segments, required this.selected, required this.onChanged, this.semanticLabel})
      : assert(segments.length >= 2 && segments.length <= 4, 'two to four segments');

  final List<Segment<T>> segments;
  final T selected;
  final ValueChanged<T>? onChanged;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final d = motionDuration(context, const Duration(milliseconds: 150));
    return Semantics(
      container: true,
      label: semanticLabel,
      child: Container(
        padding: EdgeInsetsDirectional.all(t.space.s4),
        decoration: BoxDecoration(color: t.colors.bgTertiary, borderRadius: BorderRadius.circular(t.radii.chip)),
        child: Row(
          children: <Widget>[
            for (final s in segments)
              Expanded(
                child: Pressable(
                  label: s.label,
                  selected: s.value == selected,
                  onTap: onChanged == null ? null : () => onChanged!(s.value),
                  style: PressStyle.tint,
                  focusRadius: t.radii.chip,
                  builder: (context, _) {
                    final on = s.value == selected;
                    final ink = on ? t.colors.accentInk : t.colors.textSecondary;
                    return AnimatedContainer(
                      duration: d,
                      alignment: Alignment.center,
                      padding: EdgeInsetsDirectional.symmetric(horizontal: t.space.s8),
                      decoration: BoxDecoration(color: on ? t.colors.accent : null, borderRadius: BorderRadius.circular(t.radii.chip)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          if (s.icon != null) ...<Widget>[AppIcon(s.icon!, size: t.space.s16, color: ink), SizedBox(width: t.space.s4)],
                          Flexible(child: Text(s.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.text.callout.copyWith(color: ink, fontWeight: FontWeight.w600))),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
