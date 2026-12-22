import 'package:flutter/widgets.dart';
import 'package:videomilla/core/models/referral_state.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_card.dart';
import 'package:videomilla/widgets/app_chip.dart';
import 'package:videomilla/widgets/loading_indicator.dart';
import 'package:videomilla/widgets/primary_button.dart';

/// The person's referral code with Copy and Share, and how many friends joined and how many credits are pending and
/// earned (blueprint F309). The code always runs left to right. The share text is neutral and never links to a
/// purchase page; the screen supplies what Share and Copy do.
class ReferralCard extends StatelessWidget {
  const ReferralCard({super.key, required this.state, this.onShare, this.onCopy});

  final ReferralState state;
  final VoidCallback? onShare;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    final code = state.code;
    return AppCard(
      label: l.referralTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Semantics(header: true, child: Text(l.referralTitle, style: t.text.title2)),
          SizedBox(height: t.space.s8),
          if (code == null)
            const Align(alignment: AlignmentDirectional.centerStart, child: AppSpinner())
          else
            Directionality(textDirection: TextDirection.ltr, child: Align(alignment: AlignmentDirectional.centerStart, child: Semantics(label: code.split('').join(' '), child: ExcludeSemantics(child: Text(code, style: t.text.mono))))),
          SizedBox(height: t.space.s16),
          Wrap(
            spacing: t.space.s8,
            runSpacing: t.space.s8,
            children: <Widget>[
              AppChip(label: l.referralInvited(state.referredCount), icon: AppIconAlias.link),
              if (state.pendingCredits > 0) AppChip(label: l.referralPendingLine(l.creditsCount(state.pendingCredits)), icon: AppIconAlias.clock),
              if (state.settledCredits > 0) AppChip(label: l.referralEarnedLine(l.creditsCount(state.settledCredits)), icon: AppIconAlias.check, tone: ChipTone.success),
            ],
          ),
          SizedBox(height: t.space.s16),
          Row(
            children: <Widget>[
              Expanded(child: SecondaryButton(label: l.referralCopy, icon: AppIconAlias.copy, onPressed: code == null ? null : onCopy)),
              SizedBox(width: t.space.s8),
              Expanded(child: PrimaryButton(label: l.referralShare, icon: AppIconAlias.share, onPressed: code == null ? null : onShare)),
            ],
          ),
        ],
      ),
    );
  }
}
