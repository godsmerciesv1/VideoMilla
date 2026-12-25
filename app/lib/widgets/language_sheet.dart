import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/core/config/language_names.dart';
import 'package:videomilla/core/providers/locale_provider.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/widgets/app_icon.dart';
import 'package:videomilla/widgets/app_sheet.dart';
import 'package:videomilla/widgets/pressable.dart';
import 'package:videomilla/widgets/sheet_parts.dart';

/// The content languages the server has enabled (blueprint F203); unreviewed ones are marked "beta translation".
/// With no list yet, only English is offered. Picking one sets the content language.
Future<void> showLanguageSheet(BuildContext context, {required LocaleProvider locale, required List<String> enabled}) {
  final languages = <String>[for (final code in supportedLanguages) if (enabled.contains(code)) code];
  if (languages.isEmpty) languages.add('en');
  return showAppSheet<void>(
    context,
    semanticLabel: AppLocalizations.of(context).languageTitle,
    builder: (sheet) {
      final t = AppTheme.of(sheet);
      final l = AppLocalizations.of(sheet);
      final current = locale.view.value.contentLanguage;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SheetTitle(l.languageTitle),
          for (final code in languages)
            Pressable(
              label: reviewedLanguages.contains(code) ? languageNames[code]! : '${languageNames[code]!}, ${l.languageBeta}',
              selected: code == current,
              style: PressStyle.tint,
              onTap: () async {
                await locale.setContent(code);
                if (sheet.mounted) Navigator.of(sheet).pop();
              },
              builder: (context, pressed) => Padding(
                padding: EdgeInsetsDirectional.symmetric(vertical: t.space.s8, horizontal: t.space.s8),
                child: Row(children: <Widget>[
                  Expanded(
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                      Text(languageNames[code]!, style: t.text.title2),
                      if (!reviewedLanguages.contains(code)) Text(l.languageBeta, style: t.text.footnote),
                    ]),
                  ),
                  if (code == current) AppIcon(AppIconAlias.check, color: t.colors.accent),
                ]),
              ),
            ),
        ],
      );
    },
  );
}
