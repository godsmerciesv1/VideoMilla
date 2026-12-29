import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/config/app_constants.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/widgets/app_row.dart';
import 'package:videomilla/widgets/app_sheet.dart';
import 'package:videomilla/widgets/section_header.dart';

/// Legal pages, licences, the Llama notice and the version (blueprint F217).
class AboutLegalScreen extends StatelessWidget {
  const AboutLegalScreen({super.key});

  Future<void> _licences(BuildContext context) async {
    final l = AppLocalizations.of(context);
    final entries = await LicenseRegistry.licenses.toList();
    if (!context.mounted) return;
    await showAppSheet<void>(
      context,
      semanticLabel: l.aboutLicences,
      builder: (sheet) {
        final t = AppTheme.of(sheet);
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          for (final e in entries) ...<Widget>[
            Text(e.packages.join(', '), style: t.text.title2),
            Text(e.paragraphs.map((p) => p.text).join('\n'), style: t.text.caption),
            SizedBox(height: t.space.s16),
          ],
        ]);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    final links = <(String, String)>[
      (l.aboutPrivacy, AppConstants.privacyUrl),
      (l.aboutTerms, AppConstants.termsUrl),
      (l.aboutSupport, AppConstants.supportUrl),
      (l.aboutChildSafety, AppConstants.childSafetyUrl),
      (l.aboutDeleteAccount, AppConstants.deleteUrl),
      (l.aboutRefunds, AppConstants.refundsUrl),
    ];
    return ScreenScaffold(
      title: l.aboutTitle,
      body: ScreenList(children: <Widget>[
        for (final (label, url) in links) AppRow(label: label, leading: AppIconAlias.link, onTap: () => app.outbound.open(Uri.parse(url))),
        SectionHeader(l.aboutLicences),
        AppRow(label: l.aboutLicences, leading: AppIconAlias.info, onTap: () => _licences(context)),
        Text(l.aboutLlama, style: t.text.footnote),
        SizedBox(height: t.space.s8),
        Text(l.aboutVersion(app.deps.services.client.version), style: t.text.footnote),
      ]),
    );
  }
}
