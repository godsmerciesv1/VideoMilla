import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/widgets/cost_confirm_sheet.dart';

/// Asks before anything is charged. A free action needs no question.
Future<bool> confirmCost(BuildContext context, AppProviders app, String label, int cost) async {
  if (cost <= 0) return true;
  return showCostConfirmSheet(
    context,
    label: label,
    cost: cost,
    wallet: app.wallet,
    purchase: app.purchase,
    auth: app.auth,
    flags: app.flags,
    language: app.locale.view.value.contentLanguage,
  );
}
