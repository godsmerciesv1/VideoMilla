import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/providers/purchase_provider.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/auth_sheet.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/loading_indicator.dart';
import 'package:videomilla/widgets/pack_card.dart';
import 'package:videomilla/widgets/primary_button.dart';

/// The packs for this platform with their state, shared by the store and wallet screens. Sign-in comes first.
class PackList extends StatefulWidget {
  const PackList({super.key});

  @override
  State<PackList> createState() => _PackListState();
}

class _PackListState extends State<PackList> {
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    AppScope.of(context).purchase.load();
  }

  Future<void> _buy(String productId) async {
    final app = AppScope.of(context);
    if (!app.auth.signedIn) {
      final ok = await showAuthSheet(context, auth: app.auth, flags: app.flags, language: app.locale.view.value.contentLanguage);
      if (!ok) return;
    }
    await app.purchase.buy(productId);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[app.purchase.view, app.flags.config]),
      builder: (context, _) {
        final v = app.purchase.view.value;
        final closed = v.phase == PurchasePhase.unavailable || !app.flags.purchasesEnabled;
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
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
                  busy: v.phase == PurchasePhase.starting && v.productId == pack.productId,
                  onTap: () => _buy(pack.productId),
                ),
              ),
          if (v.phase.name == 'pending') Text(l.packsPending, style: t.text.callout),
          if (v.creditsAdded != null) Text(l.storeAdded(l.creditsCount(v.creditsAdded!)), style: t.text.title2),
          if (v.error != null) ErrorState(error: v.error!),
          if (app.deps.services.platform == 'android') SecondaryButton(label: l.storeRestore, onPressed: app.purchase.restore),
        ]);
      },
    );
  }
}
