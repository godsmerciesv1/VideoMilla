import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/widgets/app_icon.dart';
import 'package:videomilla/widgets/pressable.dart';

enum ButtonTone { accent, destructive }

const double _disabledOpacity = 0.45;

/// The filled action button (blueprint F171): accent fill, contrasting label, fully round, at least 48 high. It
/// shrinks to 0.97 when pressed and fades when disabled. Outlined primary buttons are forbidden.
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({super.key, required this.label, required this.onPressed, this.loading = false, this.icon, this.tone = ButtonTone.accent, this.expand = true});

  final String label;

  /// Null disables the button.
  final VoidCallback? onPressed;

  /// Shows a spinner and ignores taps.
  final bool loading;
  final AppIconAlias? icon;
  final ButtonTone tone;

  /// Fill the available width.
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final c = AppTheme.of(context).colors;
    return _ButtonBase(
      label: label,
      onPressed: onPressed,
      loading: loading,
      icon: icon,
      expand: expand,
      fill: tone == ButtonTone.destructive ? c.error : c.accent,
      ink: c.accentInk,
    );
  }
}

/// A quieter button for the second action next to a primary one (cancel, report). Filled with the soft tertiary
/// fill, never outlined.
class SecondaryButton extends StatelessWidget {
  const SecondaryButton({super.key, required this.label, required this.onPressed, this.icon, this.expand = true});

  final String label;
  final VoidCallback? onPressed;
  final AppIconAlias? icon;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final c = AppTheme.of(context).colors;
    return _ButtonBase(label: label, onPressed: onPressed, loading: false, icon: icon, expand: expand, fill: c.bgTertiary, ink: c.textPrimary);
  }
}

class _ButtonBase extends StatelessWidget {
  const _ButtonBase({required this.label, required this.onPressed, required this.loading, required this.icon, required this.expand, required this.fill, required this.ink});

  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final AppIconAlias? icon;
  final bool expand;
  final Color fill;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final enabled = onPressed != null && !loading;
    return Opacity(
      opacity: (onPressed == null && !loading) ? _disabledOpacity : 1,
      child: Pressable(
        label: label,
        onTap: enabled ? onPressed : null,
        style: PressStyle.scale,
        focusRadius: t.radii.button,
        builder: (context, _) => Container(
          height: t.space.control,
          padding: EdgeInsetsDirectional.symmetric(horizontal: t.space.s24),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(t.radii.button)),
          child: Row(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              if (loading)
                ButtonSpinner(color: ink)
              else ...<Widget>[
                if (icon != null) ...<Widget>[AppIcon(icon!, size: t.space.s24 - t.space.s2, color: ink), SizedBox(width: t.space.s8)],
                Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: t.text.button.copyWith(color: ink))),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The small spinner inside a loading button. It stands still when Reduce Motion is on.
class ButtonSpinner extends StatefulWidget {
  const ButtonSpinner({super.key, required this.color});

  final Color color;

  @override
  State<ButtonSpinner> createState() => _ButtonSpinnerState();
}

class _ButtonSpinnerState extends State<ButtonSpinner> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final size = t.space.s24;
    return Semantics(
      liveRegion: true,
      child: SizedBox(width: size, height: size, child: RotationTransition(turns: _c, child: CustomPaint(painter: _ArcPainter(widget.color, t.space.s2 + t.space.s2 / 2)))),
    );
  }
}

class _ArcPainter extends CustomPainter {
  _ArcPainter(this.color, this.stroke);

  final Color color;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect.deflate(stroke / 2), 0, 4.2, false, paint);
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.color != color || old.stroke != stroke;
}
