import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';

/// A spinning arc (blueprint F183) in the token colours. It stands still when Reduce Motion is on.
class AppSpinner extends StatefulWidget {
  const AppSpinner({super.key, this.color, this.size, this.semanticLabel});

  final Color? color;
  final double? size;

  /// What a screen reader says. The general "Loading" by default.
  final String? semanticLabel;

  @override
  State<AppSpinner> createState() => _AppSpinnerState();
}

class _AppSpinnerState extends State<AppSpinner> with SingleTickerProviderStateMixin {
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
    final size = widget.size ?? t.space.s24;
    return Semantics(
      liveRegion: true,
      label: widget.semanticLabel ?? AppLocalizations.of(context).loadingLabel,
      child: ExcludeSemantics(
        child: SizedBox(
          width: size,
          height: size,
          child: RotationTransition(turns: _c, child: CustomPaint(painter: _ArcPainter(widget.color ?? t.colors.accent, size / 8))),
        ),
      ),
    );
  }
}

class _ArcPainter extends CustomPainter {
  _ArcPainter(this.color, this.stroke);

  final Color color;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc((Offset.zero & size).deflate(stroke / 2), 0, 4.2, false, paint);
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.color != color || old.stroke != stroke;
}

/// A thin progress bar: a known [value] from 0 to 1, or null for "working, no end in sight". The moving bar stands
/// still under Reduce Motion.
class AppProgressBar extends StatefulWidget {
  const AppProgressBar({super.key, this.value, this.color, this.semanticLabel});

  final double? value;
  final Color? color;
  final String? semanticLabel;

  @override
  State<AppProgressBar> createState() => _AppProgressBarState();
}

class _AppProgressBarState extends State<AppProgressBar> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));
  static const double _height = 6;
  static const double _movingShare = 0.35;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final moving = widget.value == null && !MediaQuery.disableAnimationsOf(context);
    if (moving && !_c.isAnimating) {
      _c.repeat();
    } else if (!moving) {
      _c.stop();
    }
  }

  @override
  void didUpdateWidget(AppProgressBar old) {
    super.didUpdateWidget(old);
    didChangeDependencies();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final color = widget.color ?? t.colors.accent;
    final v = widget.value?.clamp(0.0, 1.0).toDouble();
    final radius = BorderRadius.circular(t.radii.chip);
    return Semantics(
      label: widget.semanticLabel ?? AppLocalizations.of(context).loadingLabel,
      value: v == null ? null : '${(v * 100).round()}%',
      child: ExcludeSemantics(
        child: ClipRRect(
          borderRadius: radius,
          child: Container(
            // The track always spans the width it is given, whatever the progress; it needs a bounded width.
            width: double.infinity,
            height: _height,
            color: t.colors.bgTertiary,
            child: v != null
                ? FractionallySizedBox(alignment: AlignmentDirectional.centerStart, widthFactor: v, child: DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: radius)))
                : AnimatedBuilder(
                    animation: _c,
                    builder: (context, _) => Align(
                      alignment: Alignment(-1 + 2 * _c.value, 0),
                      child: FractionallySizedBox(widthFactor: _movingShare, child: DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: radius))),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
