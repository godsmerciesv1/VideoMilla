import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';

/// The title every sheet in this folder starts with.
class SheetTitle extends StatelessWidget {
  const SheetTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Padding(
      padding: EdgeInsetsDirectional.only(bottom: t.space.s16),
      child: Semantics(header: true, child: Text(text, style: t.text.title1)),
    );
  }
}
