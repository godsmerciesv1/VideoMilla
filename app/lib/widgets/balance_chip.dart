import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_chip.dart';
import 'package:videomilla/widgets/pressable.dart';

/// The credit balance in the navigation bar (blueprint F190). Tap it to open the wallet. A warning mark replaces the
/// coin when credits are owed after a refund. Before the first read it shows a dash.
class BalanceChip extends StatelessWidget {
  const BalanceChip({super.key, required this.balance, this.owed = 0, this.loaded = true, this.onTap});

  final int balance;

  /// Credits owed after a refund or chargeback. Above zero, spending is blocked.
  final int owed;
  final bool loaded;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    final locale = Localizations.localeOf(context).toString();
    final number = loaded ? NumberFormat.decimalPattern(locale).format(balance) : '–';
    final owing = owed > 0;
    final spoken = !loaded ? l.loadingLabel : (owing ? l.balanceOwedSemantics(balance, owed) : l.balanceSemantics(balance));
    return Pressable(
      label: spoken,
      onTap: onTap,
      focusRadius: t.radii.chip,
      builder: (context, _) => Center(child: AppChip(label: number, icon: owing ? AppIconAlias.warning : AppIconAlias.credits, tone: owing ? ChipTone.error : ChipTone.accent)),
    );
  }
}
