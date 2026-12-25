import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/core/providers/auth_provider.dart';
import 'package:videomilla/core/providers/flags_provider.dart';
import 'package:videomilla/core/providers/purchase_provider.dart';
import 'package:videomilla/core/providers/wallet_provider.dart';
import 'package:videomilla/widgets/app_sheet.dart';
import 'package:videomilla/widgets/pack_sheet.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/sheet_parts.dart';

/// Every paid action goes through this (blueprint F192): what it costs and what is left after. True only when the
/// person agrees. When they cannot afford it, the button leads to the packs and the answer is false.
Future<bool> showCostConfirmSheet(
  BuildContext context, {
  required String label,
  required int cost,
  required WalletProvider wallet,
  required PurchaseProvider purchase,
  required AuthProvider auth,
  required FlagsProvider flags,
  required String language,
}) async {
  final preview = wallet.preview(cost);
  final blocked = preview.shortBy > 0 || wallet.hasDebt;
  final answer = await showAppSheet<bool>(
    context,
    semanticLabel: AppLocalizations.of(context).costTitle,
    builder: (sheet) {
      final t = AppTheme.of(sheet);
      final l = AppLocalizations.of(sheet);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SheetTitle(label),
          Text(l.costCharge(l.creditsCount(cost)), style: t.text.title2),
          SizedBox(height: t.space.s8),
          Text(
            wallet.hasDebt ? l.errorCredits : (preview.shortBy > 0 ? l.costShort(l.creditsCount(preview.shortBy)) : l.costAfter(l.creditsCount(preview.balanceAfter))),
            style: t.text.callout,
          ),
          SizedBox(height: t.space.s24),
          PrimaryButton(label: blocked ? l.costBuy : l.costConfirm, onPressed: () => Navigator.of(sheet).pop(true)),
          SizedBox(height: t.space.s8),
          SecondaryButton(label: l.actionCancel, onPressed: () => Navigator.of(sheet).pop(false)),
        ],
      );
    },
  );
  if (answer != true) return false;
  if (!blocked) return true;
  if (context.mounted) {
    await showPackSheet(context, purchase: purchase, wallet: wallet, auth: auth, flags: flags, language: language, cost: cost);
  }
  return false;
}
