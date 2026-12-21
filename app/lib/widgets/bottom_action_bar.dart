import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';

/// The fixed bar with the primary button over a hairline border (blueprint F176). When the keyboard opens the bar
/// goes away together with its border and gap, so the layout does not jump, and it comes back when the keyboard
/// closes. It adds the bottom safe area itself.
class BottomActionBar extends StatelessWidget {
  const BottomActionBar({super.key, required this.primary, this.secondary});

  final Widget primary;
  final Widget? secondary;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final safe = MediaQuery.paddingOf(context).bottom;
    return AnimatedSize(
      duration: motionDuration(context, const Duration(milliseconds: 150)),
      alignment: AlignmentDirectional.bottomCenter,
      child: keyboard
          ? const SizedBox(width: double.infinity)
          : DecoratedBox(
              decoration: BoxDecoration(color: t.colors.bgPrimary, border: Border(top: BorderSide(color: t.colors.borderSubtle, width: hairline(context)))),
              child: Padding(
                padding: EdgeInsetsDirectional.only(start: t.space.s16, end: t.space.s16, top: t.space.s16, bottom: t.space.s16 + safe),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: t.space.sheetMaxWidth),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[primary, if (secondary != null) ...<Widget>[SizedBox(height: t.space.s8), secondary!]],
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
