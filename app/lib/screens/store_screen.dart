import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/pack_list.dart';
import 'package:videomilla/screens/screen_scaffold.dart';

/// The packs and the balance (blueprint F214).
class StoreScreen extends StatelessWidget {
  const StoreScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    return ListenableBuilder(
      listenable: app.wallet.view,
      builder: (context, _) => ScreenScaffold(
        title: l.storeTitle,
        body: ScreenList(children: <Widget>[
          Text(l.creditsCount(app.wallet.balance), style: t.text.title1),
          SizedBox(height: t.space.s16),
          const PackList(),
        ]),
      ),
    );
  }
}
