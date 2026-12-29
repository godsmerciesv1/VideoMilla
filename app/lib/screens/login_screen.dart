import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/widgets/auth_sheet.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/primary_button.dart';

/// Full-page sign-in (blueprint F314). Opened from the email link with its [token], it says who will be signed in
/// and waits for one tap (decision D-166).
class LoginScreen extends StatelessWidget {
  const LoginScreen({super.key, this.token, this.email});

  final String? token;
  final String? email;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    final nav = AppNavScope.of(context);
    final link = token;
    final who = email;
    return ListenableBuilder(
      listenable: app.auth.view,
      builder: (context, _) {
        final v = app.auth.view.value;
        return ScreenScaffold(
          title: l.authTitle,
          body: ScreenList(children: <Widget>[
            Text(link == null ? l.authSubtitle : (who == null ? l.loginConfirm : l.loginSigningIn(who)), style: t.text.title2),
            SizedBox(height: t.space.s24),
            PrimaryButton(
              label: link == null ? l.authTitle : l.actionContinue,
              loading: v.busy,
              onPressed: v.busy
                  ? null
                  : () async {
                      if (link == null) {
                        if (await showAuthSheet(context, auth: app.auth, flags: app.flags, language: app.locale.view.value.contentLanguage)) nav.back();
                      } else if (await app.auth.verifyToken(link)) {
                        nav.go(AppRoute.home);
                      }
                    },
            ),
            if (v.error != null) ...<Widget>[SizedBox(height: t.space.s16), ErrorState(error: v.error!)],
          ]),
        );
      },
    );
  }
}
