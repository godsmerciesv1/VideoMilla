import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/config/app_constants.dart';
import 'package:videomilla/core/providers/referral_provider.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/widgets/app_dialog.dart';
import 'package:videomilla/widgets/app_row.dart';
import 'package:videomilla/widgets/app_snackbar.dart';
import 'package:videomilla/widgets/app_text_field.dart';
import 'package:videomilla/widgets/auth_sheet.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/referral_card.dart';
import 'package:videomilla/widgets/section_header.dart';

/// Who is signed in, their devices, referrals, sign out and delete (blueprint F313).
class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final TextEditingController _code = TextEditingController();
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    _load();
  }

  Future<void> _load() async {
    final app = AppScope.of(context);
    await app.auth.load();
    if (!app.auth.signedIn) return;
    await app.auth.loadDevices();
    await app.referral.load();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    final app = AppScope.of(context);
    if (await showAuthSheet(context, auth: app.auth, flags: app.flags, language: app.locale.view.value.contentLanguage) && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[app.auth.view, app.referral.view]),
      builder: (context, _) {
        final a = app.auth.view.value;
        final r = app.referral.view.value;
        final code = r.state.code;
        return ScreenScaffold(
          title: l.accountTitle,
          body: ScreenList(children: <Widget>[
            if (!app.auth.signedIn) ...<Widget>[
              Text(l.authSubtitle, style: t.text.callout),
              SizedBox(height: t.space.s16),
              PrimaryButton(label: l.authTitle, onPressed: _signIn),
            ] else ...<Widget>[
              AppRow(label: a.account.email ?? l.accountSignedIn, leading: AppIconAlias.info, chevron: false),
              SectionHeader(l.accountDevices),
              for (final d in a.devices)
                AppRow(
                  label: d.platform == 'web' ? l.accountDeviceWeb : l.accountDeviceAndroid,
                  value: d.isCurrent ? l.accountThisDevice : null,
                  leading: AppIconAlias.delete,
                  chevron: false,
                  onTap: d.isCurrent ? null : () => app.auth.removeDevice(d.id),
                ),
              ReferralCard(
                state: r.state,
                onCopy: code == null
                    ? null
                    : () async {
                        await Clipboard.setData(ClipboardData(text: code));
                        if (context.mounted) showAppSnackbar(context, l.actionCopied, tone: SnackbarTone.success);
                      },
                onShare: () async {
                  final text = await app.referral.shareText();
                  if (text != null) await app.outbound.shareText(text);
                },
              ),
              if (r.state.appliedCode == null && !app.wallet.everPurchased) ...<Widget>[
                AppTextField(controller: _code, hint: l.authReferralHint, semanticLabel: l.authReferralHint),
                SecondaryButton(
                  label: l.accountApplyCode,
                  onPressed: () async {
                    if (ReferralProvider.looksValid(_code.text)) await app.referral.apply(ReferralProvider.normalize(_code.text));
                  },
                ),
              ],
              SecondaryButton(label: l.accountSignOut, onPressed: () async {
                if (await app.auth.signOut()) await app.wallet.refresh();
              }),
              AppRow(
                label: l.accountDelete,
                leading: AppIconAlias.delete,
                destructive: true,
                onTap: () async {
                  if (!await showAppConfirm(context, title: l.accountDelete, message: l.settingsDeleteBody, confirmLabel: l.actionDelete, cancelLabel: l.actionCancel, destructive: true)) return;
                  if (await app.auth.deleteAccount()) await app.wallet.refresh();
                },
              ),
            ],
            AppRow(label: l.aboutRefunds, leading: AppIconAlias.link, onTap: () => app.outbound.open(Uri.parse(AppConstants.refundsUrl))),
            if (a.error != null) ErrorState(error: a.error!),
            if (r.error != null) ErrorState(error: r.error!),
          ]),
        );
      },
    );
  }
}
