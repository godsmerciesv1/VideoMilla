import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/widgets/app_nav_bar.dart';

/// The frame of every screen: navigation bar, centred content, and a fixed bottom bar.
class ScreenScaffold extends StatelessWidget {
  const ScreenScaffold({super.key, required this.title, required this.body, this.bottomBar, this.actions = const <Widget>[], this.canGoBack = true, this.wordmark = false});

  final String title;
  final Widget body;
  final Widget? bottomBar;
  final List<Widget> actions;
  final bool canGoBack;
  final bool wordmark;

  static const double maxWidth = 960;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final bottom = bottomBar;
    return ColoredBox(
      color: t.colors.bgPrimary,
      child: SafeArea(
        bottom: bottom == null,
        child: Column(
          children: <Widget>[
            AppNavBar(title: title, wordmark: wordmark, actions: actions, onBack: canGoBack ? () => AppNavScope.of(context).back() : null),
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: maxWidth), child: SizedBox(width: double.infinity, child: body)),
              ),
            ),
            ?bottom,
          ],
        ),
      ),
    );
  }
}

/// A scrolling column with the screen's side margins.
class ScreenList extends StatelessWidget {
  const ScreenList({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return SingleChildScrollView(
      padding: EdgeInsetsDirectional.all(t.space.s16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }
}

/// A short message for the person, with the app's own words.
String stringsOf(BuildContext context, String Function(AppLocalizations l) pick) => pick(AppLocalizations.of(context));
