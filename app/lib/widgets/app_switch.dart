import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/widgets/pressable.dart';

/// An on and off switch in a 48 point target (blueprint F180). The thumb slides in 200 ms, or at once under Reduce
/// Motion. [label] is what a screen reader says; it is read together with "on" or "off".
class AppSwitch extends StatelessWidget {
  const AppSwitch({super.key, required this.value, required this.onChanged, required this.label});

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String label;

  static const double _trackWidth = 52;
  static const double _trackHeight = 32;
  static const double _inset = 2;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final d = motionDuration(context, const Duration(milliseconds: 200));
    return Pressable(
      label: label,
      toggled: value,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      style: PressStyle.tint,
      focusRadius: t.radii.chip,
      builder: (context, _) => Center(
        child: AnimatedContainer(
          duration: d,
          width: _trackWidth,
          height: _trackHeight,
          padding: const EdgeInsetsDirectional.all(_inset),
          decoration: BoxDecoration(color: value ? t.colors.accent : t.colors.borderSubtle, borderRadius: BorderRadius.circular(t.radii.chip)),
          child: AnimatedAlign(
            duration: d,
            alignment: value ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
            child: Container(
              width: _trackHeight - _inset * 2,
              height: _trackHeight - _inset * 2,
              decoration: BoxDecoration(color: value ? t.colors.accentInk : t.colors.bgSecondary, shape: BoxShape.circle),
            ),
          ),
        ),
      ),
    );
  }
}
