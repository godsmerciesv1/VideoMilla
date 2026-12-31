import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/screens/pack_list.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/widgets/app_row.dart';
import 'package:videomilla/widgets/app_snackbar.dart';
import 'package:videomilla/widgets/section_header.dart';

/// Balance, debt, Support ID, packs and the way to the account (blueprint F215).
class WalletScreen extends StatefulWidget {
  const WalletScreen({super.key});

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> {
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    AppScope.of(context).wallet.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    return ListenableBuilder(
      listenable: app.wallet.view,
      builder: (context, _) {
        final w = app.wallet.view.value.state;
        final id = w.supportId;
        return ScreenScaffold(
          title: l.walletTitle,
          body: ScreenList(children: <Widget>[
            Text(l.creditsCount(w.balance), style: t.text.headline),
            if (w.owed > 0) Text(l.walletOwed(l.creditsCount(w.owed)), style: t.text.callout.copyWith(color: t.colors.error)),
            if (id != null)
              AppRow(
                label: l.walletSupportId,
                value: id,
                leading: AppIconAlias.info,
                chevron: false,
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: id));
                  if (context.mounted) showAppSnackbar(context, l.actionCopied, tone: SnackbarTone.success);
                },
              ),
            SectionHeader(l.packsTitle),
            const PackList(),
            SizedBox(height: t.space.s16),
            AppRow(label: l.accountTitle, leading: AppIconAlias.link, onTap: () => AppNavScope.of(context).go(AppRoute.account)),
          ]),
        );
      },
    );
  }
}
