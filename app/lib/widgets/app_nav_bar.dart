import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_icon.dart';

/// The navigation bar (blueprint F175): a row for the back button and the actions, then a large title. The
/// wordmark replaces the title on Home only. It adds the top safe area itself, so a screen does not wrap it.
class AppNavBar extends StatelessWidget {
  const AppNavBar({super.key, required this.title, this.onBack, this.actions = const <Widget>[], this.wordmark = false});

  final String title;

  /// Shows the back button when given.
  final VoidCallback? onBack;

  /// Round 40 by 40 icon buttons ([AppIconButton]) on the trailing side.
  final List<Widget> actions;

  /// Draws the product name in the brand face instead of [title]. Home only.
  final bool wordmark;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    final top = MediaQuery.paddingOf(context).top;
    return Container(
      color: t.colors.bgPrimary,
      padding: EdgeInsetsDirectional.only(top: top),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            height: t.space.minTarget + t.space.s8,
            child: Padding(
              padding: EdgeInsetsDirectional.symmetric(horizontal: t.space.s8),
              child: Row(
                children: <Widget>[
                  if (onBack != null) AppIconButton(icon: AppIconAlias.back, label: l.actionBack, onTap: onBack),
                  const Spacer(),
                  for (final a in actions) a,
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsetsDirectional.only(start: t.space.s16, end: t.space.s16, bottom: t.space.s8),
            child: wordmark
                ? Semantics(header: true, child: Text(l.appName, style: t.text.brand))
                : Semantics(header: true, child: Text(title, style: t.text.headline)),
          ),
        ],
      ),
    );
  }
}
