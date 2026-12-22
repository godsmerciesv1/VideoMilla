import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_card.dart';
import 'package:videomilla/widgets/app_chip.dart';
import 'package:videomilla/widgets/app_icon.dart';
import 'package:videomilla/widgets/loading_indicator.dart';

/// One credit pack (blueprint F191): the credits, the price string (from the store on Android, from Polar on the
/// web, never typed into the app) and the line every pack carries, "All purchases are final". [highlighted] marks
/// the smallest pack that covers a shortfall. Without a price it shows the credits alone.
class PackCard extends StatelessWidget {
  const PackCard({super.key, required this.credits, this.priceLabel, this.onTap, this.highlighted = false, this.busy = false});

  final int credits;
  final String? priceLabel;
  final VoidCallback? onTap;
  final bool highlighted;

  /// This pack's purchase is under way.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    final creditsText = l.creditsCount(credits);
    return AppCard(
      label: priceLabel == null ? creditsText : '$creditsText, $priceLabel',
      onTap: busy ? null : onTap,
      highlighted: highlighted,
      child: Row(
        children: <Widget>[
          AppIcon(AppIconAlias.credits, color: t.colors.accent),
          SizedBox(width: t.space.s16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(creditsText, style: t.text.title2),
                SizedBox(height: t.space.s2),
                Text(l.packFinalSale, style: t.text.footnote),
                if (highlighted) ...<Widget>[SizedBox(height: t.space.s4), AppChip(label: l.packBestFit, icon: AppIconAlias.check, tone: ChipTone.accent)],
              ],
            ),
          ),
          SizedBox(width: t.space.s8),
          if (busy) const AppSpinner() else if (priceLabel != null) Text(priceLabel!, style: t.text.title2.copyWith(color: t.colors.accent)),
        ],
      ),
    );
  }
}
