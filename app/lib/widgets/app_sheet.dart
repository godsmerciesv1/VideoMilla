import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';

/// Opens a bottom sheet (blueprint F178): a dark scrim, a rounded top, a drag handle and a 400 ms slide that
/// Reduce Motion makes instant. Escape, a tap on the scrim and a swipe down on the handle close it. Pop it with a
/// value to answer the future. On wide screens it is centred and at most 560 wide.
Future<T?> showAppSheet<T>(BuildContext context, {required WidgetBuilder builder, bool dismissible = true, String? semanticLabel}) {
  return Navigator.of(context, rootNavigator: true).push<T>(
    _AppSheetRoute<T>(builder: builder, dismissible: dismissible, label: semanticLabel, duration: motionDuration(context, const Duration(milliseconds: 400))),
  );
}

class _AppSheetRoute<T> extends PopupRoute<T> {
  _AppSheetRoute({required this.builder, required this.dismissible, required this.label, required this.duration});

  final WidgetBuilder builder;
  final bool dismissible;
  final String? label;
  final Duration duration;

  @override
  Duration get transitionDuration => duration;

  @override
  Duration get reverseTransitionDuration => duration;

  // The scrim is drawn with the theme in buildTransitions, so no colour is fixed here.
  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => label;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    return Semantics(
      scopesRoute: true,
      namesRoute: label != null,
      explicitChildNodes: true,
      label: label,
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          if (dismissible) const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop(),
        },
        child: FocusScope(
          autofocus: true,
          child: FocusTraversalGroup(
            child: Align(alignment: AlignmentDirectional.bottomCenter, child: _SheetBody(dismissible: dismissible, child: Builder(builder: builder))),
          ),
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    final t = AppTheme.of(context);
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOut, reverseCurve: Curves.easeIn);
    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: dismissible ? () => Navigator.of(context).maybePop() : null,
            child: FadeTransition(opacity: curved, child: ColoredBox(color: t.colors.scrim)),
          ),
        ),
        SlideTransition(position: Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero).animate(curved), child: child),
      ],
    );
  }
}

class _SheetBody extends StatelessWidget {
  const _SheetBody({required this.child, required this.dismissible});

  final Widget child;
  final bool dismissible;

  static const double _swipeSpeed = 600;
  static const double _handleWidth = 40;
  static const double _handleHeight = 5;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final mq = MediaQuery.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: t.space.sheetMaxWidth, maxHeight: mq.size.height * 0.9),
      child: Container(
        padding: EdgeInsetsDirectional.only(bottom: mq.viewInsets.bottom > 0 ? mq.viewInsets.bottom : mq.padding.bottom),
        decoration: BoxDecoration(color: t.colors.bgSecondary, borderRadius: BorderRadiusDirectional.vertical(top: Radius.circular(t.radii.sheet))),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragEnd: dismissible
                  ? (d) {
                      if ((d.primaryVelocity ?? 0) > _swipeSpeed) Navigator.of(context).maybePop();
                    }
                  : null,
              child: SizedBox(
                height: t.space.s24 + t.space.s8,
                child: Center(child: Container(width: _handleWidth, height: _handleHeight, decoration: BoxDecoration(color: t.colors.borderSubtle, borderRadius: BorderRadius.circular(t.radii.chip)))),
              ),
            ),
            Flexible(child: SingleChildScrollView(padding: EdgeInsetsDirectional.only(start: t.space.s16, end: t.space.s16, bottom: t.space.s16), child: child)),
          ],
        ),
      ),
    );
  }
}
