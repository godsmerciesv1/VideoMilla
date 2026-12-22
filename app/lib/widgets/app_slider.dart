import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:videomilla/core/models/motion_plan.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/colors.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_icon.dart';

/// A discrete slider from 0 to [max], one step per whole number (blueprint F184). With a [zone] it is the animation
/// slider: the thumb and the filled track take the zone colour and an icon beside the track names the zone, so
/// colour is never the only signal; with a [recommended] value a tick and the word "Recommended" mark it. Without
/// them it is a plain slider (the sound volume). Drag it, tap the track, or use the arrow, Page, Home and End keys.
/// Screen readers get the value and increase and decrease actions. It mirrors in right-to-left layouts.
class AppSlider extends StatefulWidget {
  const AppSlider({
    super.key,
    required this.max,
    required this.value,
    required this.onChanged,
    required this.semanticLabel,
    this.recommended,
    this.zone,
    this.valueLabel,
    this.pageStep,
  });

  final int max;
  final int value;
  final ValueChanged<int>? onChanged;
  final String semanticLabel;
  final int? recommended;
  final AnimationZone? zone;

  /// What the thumb shows instead of the number.
  final String? valueLabel;

  /// How far Page Up and Page Down move. A third of the range by default.
  final int? pageStep;

  static Color zoneColor(AppColors c, AnimationZone zone) {
    switch (zone) {
      case AnimationZone.green:
        return c.success;
      case AnimationZone.amber:
        return c.warning;
      case AnimationZone.red:
        return c.error;
    }
  }

  static AppIconAlias zoneIcon(AnimationZone zone) {
    switch (zone) {
      case AnimationZone.green:
        return AppIconAlias.check;
      case AnimationZone.amber:
        return AppIconAlias.warning;
      case AnimationZone.red:
        return AppIconAlias.alert;
    }
  }

  @override
  State<AppSlider> createState() => _AppSliderState();
}

class _AppSliderState extends State<AppSlider> {
  static const double _thumb = 36;
  static const double _track = 8;
  static const double _tickWidth = 3;
  bool _focused = false;

  int get _value => widget.value.clamp(0, widget.max).toInt();

  void _set(int v) {
    final next = v.clamp(0, widget.max).toInt();
    if (widget.onChanged != null && next != _value) widget.onChanged!(next);
  }

  void _fromDx(double dx, double width, TextDirection dir) {
    final usable = width - _thumb;
    if (usable <= 0 || widget.max == 0) return;
    var f = ((dx - _thumb / 2) / usable).clamp(0.0, 1.0).toDouble();
    if (dir == TextDirection.rtl) f = 1 - f;
    _set((f * widget.max).round());
  }

  KeyEventResult _key(FocusNode node, KeyEvent e, TextDirection dir) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (widget.onChanged == null) return KeyEventResult.ignored;
    final page = widget.pageStep ?? (widget.max / 3).round().clamp(1, widget.max == 0 ? 1 : widget.max).toInt();
    final forward = dir == TextDirection.rtl ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowRight;
    final backward = dir == TextDirection.rtl ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft;
    final k = e.logicalKey;
    if (k == forward || k == LogicalKeyboardKey.arrowUp) {
      _set(_value + 1);
    } else if (k == backward || k == LogicalKeyboardKey.arrowDown) {
      _set(_value - 1);
    } else if (k == LogicalKeyboardKey.pageUp) {
      _set(_value + page);
    } else if (k == LogicalKeyboardKey.pageDown) {
      _set(_value - page);
    } else if (k == LogicalKeyboardKey.home) {
      _set(0);
    } else if (k == LogicalKeyboardKey.end) {
      _set(widget.max);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    final dir = Directionality.of(context);
    final zone = widget.zone;
    final fill = zone == null ? t.colors.accent : AppSlider.zoneColor(t.colors, zone);
    final rowHeight = t.space.minTarget;
    final fraction = widget.max == 0 ? 0.0 : _value / widget.max;
    final rec = widget.recommended;
    final hasTick = rec != null && widget.max > 0;
    final zoneName = zone == null ? '' : _zoneName(l, zone);
    final spoken = zone == null ? l.sliderValue(_value, widget.max) : '${l.sliderValue(_value, widget.max)}, $zoneName';
    final d = motionDuration(context, const Duration(milliseconds: 150));

    final slider = LayoutBuilder(
      builder: (context, c) {
        final width = c.maxWidth;
        final usable = (width - _thumb).clamp(0.0, double.infinity).toDouble();
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: widget.onChanged == null ? null : (d) => _fromDx(d.localPosition.dx, width, dir),
          onHorizontalDragStart: widget.onChanged == null ? null : (d) => _fromDx(d.localPosition.dx, width, dir),
          onHorizontalDragUpdate: widget.onChanged == null ? null : (d) => _fromDx(d.localPosition.dx, width, dir),
          child: SizedBox(
            height: rowHeight + (hasTick ? t.space.s24 : 0),
            child: Stack(
              children: <Widget>[
                PositionedDirectional(
                  start: _thumb / 2,
                  end: _thumb / 2,
                  top: (rowHeight - _track) / 2,
                  height: _track,
                  child: Container(
                    decoration: BoxDecoration(color: t.colors.bgTertiary, borderRadius: BorderRadius.circular(t.radii.chip)),
                    child: FractionallySizedBox(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: fraction,
                      child: AnimatedContainer(duration: d, decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(t.radii.chip))),
                    ),
                  ),
                ),
                if (hasTick)
                  PositionedDirectional(
                    start: _thumb / 2 + (rec / widget.max).clamp(0.0, 1.0) * usable - _tickWidth / 2,
                    top: (rowHeight - _track) / 2 - t.space.s4,
                    child: Container(width: _tickWidth, height: _track + t.space.s8, decoration: BoxDecoration(color: t.colors.textSecondary, borderRadius: BorderRadius.circular(t.radii.chip))),
                  ),
                PositionedDirectional(
                  start: fraction * usable,
                  top: (rowHeight - _thumb) / 2,
                  child: AnimatedContainer(
                    duration: d,
                    width: _thumb,
                    height: _thumb,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: fill, shape: BoxShape.circle, border: _focused ? Border.all(color: t.colors.borderFocus, width: 3) : null),
                    child: Text(widget.valueLabel ?? '$_value', maxLines: 1, style: t.text.footnote.copyWith(color: t.colors.accentInk, fontWeight: FontWeight.w700)),
                  ),
                ),
                if (hasTick)
                  PositionedDirectional(
                    start: 0,
                    end: 0,
                    top: rowHeight,
                    child: Align(alignment: AlignmentDirectional((2 * (rec / widget.max) - 1).clamp(-1.0, 1.0).toDouble(), 0), child: Text(l.sliderRecommended, style: t.text.footnote)),
                  ),
              ],
            ),
          ),
        );
      },
    );

    return Semantics(
      slider: true,
      label: widget.semanticLabel,
      value: spoken,
      increasedValue: l.sliderValue((_value + 1).clamp(0, widget.max).toInt(), widget.max),
      decreasedValue: l.sliderValue((_value - 1).clamp(0, widget.max).toInt(), widget.max),
      onIncrease: widget.onChanged == null ? null : () => _set(_value + 1),
      onDecrease: widget.onChanged == null ? null : () => _set(_value - 1),
      child: ExcludeSemantics(
        child: Focus(
          onFocusChange: (f) => setState(() => _focused = f),
          onKeyEvent: (n, e) => _key(n, e, dir),
          child: Row(
            children: <Widget>[
              Expanded(child: slider),
              if (zone != null) ...<Widget>[SizedBox(width: t.space.s8), AppIcon(AppSlider.zoneIcon(zone), size: t.space.s24, color: fill)],
            ],
          ),
        ),
      ),
    );
  }

  static String _zoneName(AppLocalizations l, AnimationZone z) {
    switch (z) {
      case AnimationZone.green:
        return l.zoneNameGreen;
      case AnimationZone.amber:
        return l.zoneNameAmber;
      case AnimationZone.red:
        return l.zoneNameRed;
    }
  }
}
