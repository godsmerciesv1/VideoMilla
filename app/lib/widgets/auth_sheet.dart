import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:videomilla/core/providers/auth_provider.dart';
import 'package:videomilla/core/providers/flags_provider.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_sheet.dart';
import 'package:videomilla/widgets/app_text_field.dart';
import 'package:videomilla/widgets/code_field.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/sheet_parts.dart';

/// Email or Google sign-in in a sheet (blueprint F311). Answers true once the person is signed in.
Future<bool> showAuthSheet(BuildContext context, {required AuthProvider auth, required FlagsProvider flags, required String language}) async {
  await showAppSheet<bool>(
    context,
    semanticLabel: AppLocalizations.of(context).authTitle,
    builder: (_) => AuthSheetBody(auth: auth, flags: flags, language: language),
  );
  if (!auth.signedIn) auth.cancelSignIn();
  return auth.signedIn;
}

class AuthSheetBody extends StatefulWidget {
  const AuthSheetBody({super.key, required this.auth, required this.flags, required this.language});

  final AuthProvider auth;
  final FlagsProvider flags;
  final String language;

  @override
  State<AuthSheetBody> createState() => _AuthSheetBodyState();
}

class _AuthSheetBodyState extends State<AuthSheetBody> {
  final TextEditingController _email = TextEditingController();
  final TextEditingController _referral = TextEditingController();
  Timer? _tick;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    widget.auth.view.addListener(_changed);
  }

  void _changed() {
    final v = widget.auth.view.value;
    if (v.pendingEmail != null && _tick == null) {
      // Only to redraw the resend countdown.
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
    if (v.signedIn && !_closed && mounted) {
      _closed = true;
      Navigator.of(context).pop(true);
    }
  }

  @override
  void dispose() {
    widget.auth.view.removeListener(_changed);
    _tick?.cancel();
    _email.dispose();
    _referral.dispose();
    super.dispose();
  }

  Future<void> _send(String email) async {
    if (email.trim().isEmpty) return;
    final code = _referral.text.trim();
    await widget.auth.requestEmail(email.trim(), language: widget.language, referralCode: code.isEmpty ? null : code);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: widget.auth.view,
      builder: (context, _) {
        final v = widget.auth.view.value;
        final sentAt = v.codeSentAt;
        final left = sentAt == null ? 0 : AuthProvider.resendAfter.inSeconds - DateTime.now().difference(sentAt).inSeconds;
        final pending = v.pendingEmail;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SheetTitle(l.authTitle),
            Text(v.sessionEnded ? l.authSessionEnded : l.authSubtitle, style: t.text.callout),
            SizedBox(height: t.space.s16),
            if (pending == null) ...<Widget>[
              AppTextField(controller: _email, hint: l.authEmailHint, semanticLabel: l.authEmailHint, keyboardType: TextInputType.emailAddress, onSubmitted: _send),
              SizedBox(height: t.space.s8),
              AppTextField(controller: _referral, hint: l.authReferralHint, semanticLabel: l.authReferralHint),
              SizedBox(height: t.space.s16),
              PrimaryButton(label: l.authSend, loading: v.busy, onPressed: v.busy ? null : () => _send(_email.text)),
              if (widget.flags.googleSignInEnabled) ...<Widget>[
                SizedBox(height: t.space.s8),
                SecondaryButton(label: l.authGoogle, onPressed: v.busy ? null : () => widget.auth.signInWithGoogle()),
              ],
            ] else ...<Widget>[
              Text(l.authCodeSent(pending), style: t.text.callout),
              SizedBox(height: t.space.s16),
              CodeField(enabled: !v.busy, hasError: v.error != null, onCompleted: (code) => widget.auth.verifyCode(code)),
              SizedBox(height: t.space.s16),
              SecondaryButton(label: left > 0 ? l.authResendWait(left) : l.authResend, onPressed: (widget.auth.canResend && !v.busy) ? () => _send(pending) : null),
            ],
            if (v.error != null) ...<Widget>[SizedBox(height: t.space.s8), ErrorState(error: v.error!)],
          ],
        );
      },
    );
  }
}
