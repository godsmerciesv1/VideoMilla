import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/core/providers/report_provider.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/widgets/app_row.dart';
import 'package:videomilla/widgets/app_sheet.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/loading_indicator.dart';
import 'package:videomilla/widgets/sheet_parts.dart';

/// Report an output (blueprint F194). The chosen reason travels with the reference as `ref#reason`.
Future<void> showReportSheet(BuildContext context, {required ReportProvider report, required String kind, required String ref}) {
  report.reset();
  return showAppSheet<void>(
    context,
    semanticLabel: AppLocalizations.of(context).reportTitle,
    builder: (_) => ListenableBuilder(
      listenable: report.view,
      builder: (context, _) {
        final t = AppTheme.of(context);
        final l = AppLocalizations.of(context);
        final v = report.view.value;
        final reasons = <(String, String)>[('unsafe', l.reportUnsafe), ('real_person', l.reportPerson), ('quality', l.reportQuality), ('other', l.reportOther)];
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SheetTitle(l.reportTitle),
            if (v.status == ReportStatus.sent)
              Semantics(liveRegion: true, child: Text(l.reportSent, style: t.text.title2))
            else if (v.status == ReportStatus.sending)
              const Center(child: AppSpinner())
            else ...<Widget>[
              Text(l.reportPrompt, style: t.text.callout),
              SizedBox(height: t.space.s8),
              for (final (id, label) in reasons) AppRow(label: label, leading: AppIconAlias.report, chevron: false, onTap: () => report.submit(kind, '$ref#$id')),
              if (v.error != null) ErrorState(error: v.error!),
            ],
          ],
        );
      },
    ),
  );
}
