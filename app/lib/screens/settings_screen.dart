import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/config/app_constants.dart';
import 'package:videomilla/core/config/language_names.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/providers/locale_provider.dart';
import 'package:videomilla/core/providers/theme_provider.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/widgets/app_dialog.dart';
import 'package:videomilla/widgets/app_row.dart';
import 'package:videomilla/widgets/app_sheet.dart';
import 'package:videomilla/widgets/app_snackbar.dart';
import 'package:videomilla/widgets/language_sheet.dart';
import 'package:videomilla/widgets/section_header.dart';
import 'package:videomilla/widgets/segmented_control.dart';

/// Where the chosen default caption style is kept.
const String captionDefaultKey = 'caption_default';

/// Settings (blueprint F216).
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  CaptionStyle _caption = CaptionStyle.bold;
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    AppScope.of(context).deps.services.store.readMeta(captionDefaultKey).then((name) {
      if (mounted && name != null) setState(() => _caption = CaptionStyle.values.where((c) => c.name == name).firstOrNull ?? CaptionStyle.bold);
    });
  }

  Future<void> _uiLanguage() {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    return showAppSheet<void>(
      context,
      semanticLabel: l.settingsUiLanguage,
      builder: (sheet) {
        Widget row(String label, String? code) => AppRow(
              label: label,
              chevron: false,
              onTap: () async {
                await app.locale.setUi(code);
                if (sheet.mounted) Navigator.of(sheet).pop();
              },
            );
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          row(l.settingsSystem, null),
          for (final code in supportedLanguages) row(languageNames[code] ?? code, code),
        ]);
      },
    );
  }

  // The export is written as a file and handed to the share sheet (a download on the web).
  Future<void> _export() async {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    try {
      final data = await app.deps.services.credits.exportData();
      final ref = await app.deps.services.store.putMedia('export', 'videomilla-data.json', Uint8List.fromList(utf8.encode(jsonEncode(data))));
      await app.deps.services.files.share(ref, mimeType: 'application/json');
    } on Object {
      if (mounted) showAppSnackbar(context, l.settingsExportFailed, tone: SnackbarTone.error);
    }
  }

  Future<void> _deleteData() async {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    if (!await showAppConfirm(context, title: l.settingsDelete, message: l.settingsDeleteBody, confirmLabel: l.actionDelete, cancelLabel: l.actionCancel, destructive: true)) return;
    final ok = await app.auth.deleteAccount();
    if (ok) await app.wallet.refresh();
    if (mounted) showAppSnackbar(context, ok ? l.settingsDeleted : l.settingsDeleteFailed, tone: ok ? SnackbarTone.success : SnackbarTone.error);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    final nav = AppNavScope.of(context);
    Widget go(String label, AppIconAlias icon, AppRoute route) => AppRow(label: label, leading: icon, onTap: () => nav.go(route));
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[app.theme.mode, app.locale.view]),
      builder: (context, _) {
        final ui = app.locale.view.value.uiLanguage;
        return ScreenScaffold(
          title: l.homeSettings,
          body: ScreenList(children: <Widget>[
            SectionHeader(l.settingsTheme),
            SegmentedControl<AppThemeMode>(
              semanticLabel: l.settingsTheme,
              selected: app.theme.mode.value,
              segments: <Segment<AppThemeMode>>[
                Segment<AppThemeMode>(value: AppThemeMode.system, label: l.settingsSystem),
                Segment<AppThemeMode>(value: AppThemeMode.light, label: l.settingsLight),
                Segment<AppThemeMode>(value: AppThemeMode.dark, label: l.settingsDark),
              ],
              onChanged: app.theme.set,
            ),
            AppRow(label: l.settingsUiLanguage, value: ui == null ? l.settingsSystem : languageNames[ui], leading: AppIconAlias.language, onTap: _uiLanguage),
            AppRow(
              label: l.languageTitle,
              value: languageNames[app.locale.view.value.contentLanguage],
              leading: AppIconAlias.language,
              onTap: () => showLanguageSheet(context, locale: app.locale, enabled: app.flags.config.value.languagesEnabled),
            ),
            SectionHeader(l.settingsCaptionDefault),
            SegmentedControl<CaptionStyle>(
              semanticLabel: l.settingsCaptionDefault,
              selected: _caption,
              segments: <Segment<CaptionStyle>>[
                Segment<CaptionStyle>(value: CaptionStyle.bold, label: l.captionBold),
                Segment<CaptionStyle>(value: CaptionStyle.clean, label: l.captionClean),
                Segment<CaptionStyle>(value: CaptionStyle.outline, label: l.captionOutline),
              ],
              onChanged: (c) {
                setState(() => _caption = c);
                app.deps.services.store.writeMeta(captionDefaultKey, c.name);
              },
            ),
            SizedBox(height: t.space.s16),
            go(l.accountTitle, AppIconAlias.link, AppRoute.account),
            go(l.walletTitle, AppIconAlias.wallet, AppRoute.wallet),
            go(l.storageTitle, AppIconAlias.download, AppRoute.storage),
            go(l.aboutTitle, AppIconAlias.info, AppRoute.about),
            AppRow(label: l.settingsExport, leading: AppIconAlias.share, onTap: _export),
            AppRow(label: l.settingsDelete, leading: AppIconAlias.delete, destructive: true, onTap: _deleteData),
            AppRow(
              label: l.settingsReportTranslation,
              leading: AppIconAlias.report,
              onTap: () => app.outbound.open(Uri(scheme: 'mailto', path: AppConstants.supportEmail, query: 'subject=Translation%20problem')),
            ),
          ]),
        );
      },
    );
  }
}
