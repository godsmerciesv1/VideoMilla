import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/core/providers/auth_provider.dart';
import 'package:videomilla/core/providers/flags_provider.dart';
import 'package:videomilla/core/providers/purchase_provider.dart';
import 'package:videomilla/core/providers/wallet_provider.dart';
import 'package:videomilla/widgets/app_sheet.dart';
import 'package:videomilla/widgets/auth_sheet.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/loading_indicator.dart';
import 'package:videomilla/widgets/pack_card.dart';
import 'package:videomilla/widgets/sheet_parts.dart';

/// The credit packs for this platform (blueprint F193): Play packs on Android, Polar packs on the web. The smallest
/// pack that covers [cost] is marked. Sign-in is asked for before a purchase starts.
Future<void> showPackSheet(
  BuildContext context, {
  required PurchaseProvider purchase,
  required WalletProvider wallet,
  required AuthProvider auth,
  required FlagsProvider flags,
  required String language,
  int cost = 0,
}) {
  if (purchase.view.value.packs.isEmpty) purchase.load();
  return showAppSheet<void>(
    context,
    semanticLabel: AppLocalizations.of(context).packsTitle,
    builder: (sheet) => ListenableBuilder(
      listenable: purchase.view,
      builder: (context, _) {
        final t = AppTheme.of(context);
        final l = AppLocalizations.of(context);
        final v = purchase.view.value;
        final best = cost > 0 ? wallet.packFor(wallet.preview(cost), purchase.asCreditPacks)?.productId : null;
        final closed = v.phase == PurchasePhase.unavailable || !flags.purchasesEnabled;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SheetTitle(l.packsTitle),
            if (closed || (v.packs.isEmpty && v.phase == PurchasePhase.idle))
              Text(l.packsEmpty, style: t.text.callout)
            else if (v.packs.isEmpty)
              const Center(child: AppSpinner())
            else
              for (final pack in v.packs)
                Padding(
                  padding: EdgeInsetsDirectional.only(bottom: t.space.s8),
                  child: PackCard(
                    credits: pack.credits,
                    priceLabel: pack.priceLabelFor(Localizations.localeOf(context).toLanguageTag()),
                    highlighted: pack.productId == best,
                    busy: v.phase == PurchasePhase.starting && v.productId == pack.productId,
                    onTap: () async {
                      if (!auth.signedIn) {
                        final ok = await showAuthSheet(context, auth: auth, flags: flags, language: language);
                        if (!ok) return;
                      }
                      await purchase.buy(pack.productId);
                    },
                  ),
                ),
            if (v.error != null) ...<Widget>[SizedBox(height: t.space.s8), ErrorState(error: v.error!)],
          ],
        );
      },
    ),
  );
}
