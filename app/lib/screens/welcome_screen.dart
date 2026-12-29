import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/widgets/app_card.dart';
import 'package:videomilla/widgets/bottom_action_bar.dart';
import 'package:videomilla/widgets/primary_button.dart';

/// Set once the welcome cards have been seen; the router reads it (p6a).
const String welcomeSeenKey = 'welcome_seen';

/// Three cards, shown once (blueprint F220).
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    final nav = AppNavScope.of(context);
    final cards = <(AppIconAlias, String, String)>[
      (AppIconAlias.create, l.welcomeHowTitle, l.welcomeHowBody),
      (AppIconAlias.play, l.welcomeSamplesTitle, l.welcomeSamplesBody),
      (AppIconAlias.credits, l.welcomeCreditsTitle, l.welcomeCreditsBody),
    ];
    return ScreenScaffold(
      title: l.appName,
      wordmark: true,
      canGoBack: false,
      body: ScreenList(children: <Widget>[
        for (final (icon, title, body) in cards)
          Padding(padding: EdgeInsetsDirectional.only(bottom: t.space.s16), child: AppCard(label: title, value: body, leading: icon)),
      ]),
      bottomBar: BottomActionBar(
        primary: PrimaryButton(
          label: l.welcomeStart,
          onPressed: () async {
            await app.deps.services.store.writeMeta(welcomeSeenKey, '1');
            nav.go(AppRoute.home);
          },
        ),
      ),
    );
  }
}
