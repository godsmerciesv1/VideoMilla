import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';

/// How a pressed control answers the finger. No ripple and no elevation anywhere (blueprint Section 20.4).
enum PressStyle {
  /// Fades to 0.7 (cards).
  opacity,

  /// Shrinks to 0.97 (buttons).
  scale,

  /// Does nothing by itself: the builder draws its own tint from the `pressed` flag (rows).
  tint,
}

const double _pressedOpacity = 0.7;
const double _pressedScale = 0.97;
const Duration _pressDuration = Duration(milliseconds: 150);

/// The one tappable primitive. It gives every control the same behaviour: a minimum 48 by 48 target, press feedback
/// that Reduce Motion turns into an instant change, keyboard activation (Enter and Space) with a visible focus ring
/// on the web, and one semantic label. A null [onTap] makes it a plain, disabled element.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.builder,
    this.onTap,
    this.label,
    this.style = PressStyle.opacity,
    this.focusRadius = 16,
    this.constrain = true,
    this.toggled,
    this.selected,
  });

  final Widget Function(BuildContext context, bool pressed) builder;
  final VoidCallback? onTap;

  /// The spoken label. When set, the children's own text is not read a second time.
  final String? label;
  final PressStyle style;

  /// Corner radius of the focus ring.
  final double focusRadius;

  /// Apply the 48 by 48 minimum target. Turn off only inside something that already is one.
  final bool constrain;

  /// Makes it a switch for screen readers (on or off) instead of a button.
  final bool? toggled;

  /// Marks it as the chosen one of a group (a segment).
  final bool? selected;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _pressed = false;
  bool _focused = false;

  bool get _enabled => widget.onTap != null;

  void _set(bool v) {
    if (_pressed != v && mounted) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    var child = widget.builder(context, _pressed);
    final d = motionDuration(context, _pressDuration);
    switch (widget.style) {
      case PressStyle.opacity:
        child = AnimatedOpacity(opacity: _pressed ? _pressedOpacity : 1, duration: d, child: child);
      case PressStyle.scale:
        child = AnimatedScale(scale: _pressed ? _pressedScale : 1, duration: d, child: child);
      case PressStyle.tint:
        break;
    }
    if (widget.constrain) {
      child = ConstrainedBox(constraints: BoxConstraints(minWidth: t.space.minTarget, minHeight: t.space.minTarget), child: child);
    }
    child = DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(widget.focusRadius),
        border: _focused ? Border.all(color: t.colors.borderFocus, width: 2) : null,
      ),
      child: child,
    );
    return Semantics(
      container: true,
      button: widget.toggled == null,
      toggled: widget.toggled,
      selected: widget.selected,
      enabled: _enabled,
      label: widget.label,
      onTap: widget.onTap,
      child: ExcludeSemantics(
        excluding: widget.label != null,
        child: FocusableActionDetector(
          enabled: _enabled,
          mouseCursor: _enabled ? SystemMouseCursors.click : MouseCursor.defer,
          onShowFocusHighlight: (v) {
            if (_focused != v && mounted) setState(() => _focused = v);
          },
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
              widget.onTap?.call();
              return null;
            }),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: _enabled ? (_) => _set(true) : null,
            onTapUp: _enabled ? (_) => _set(false) : null,
            onTapCancel: _enabled ? () => _set(false) : null,
            onTap: widget.onTap,
            child: child,
          ),
        ),
      ),
    );
  }
}
