import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/providers/render_provider.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/widgets/app_row.dart';
import 'package:videomilla/widgets/app_snackbar.dart';
import 'package:videomilla/widgets/bottom_action_bar.dart';
import 'package:videomilla/widgets/empty_state.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/loading_indicator.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/report_sheet.dart';
import 'package:videomilla/widgets/video_preview.dart';

/// The finished video (blueprint F213): watch, save, share, report, next episode.
class PreviewScreen extends StatelessWidget {
  const PreviewScreen({super.key});

  Future<void> _save(BuildContext context) async {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final saved = await app.render.save();
    if (context.mounted) showAppSnackbar(context, saved == null ? l.previewSaveFailed : l.previewSaved, tone: saved == null ? SnackbarTone.error : SnackbarTone.success);
  }

  // A project in a series gets the next episode (the summary is brought up to date first); any other starts one.
  Future<void> _series(BuildContext context) async {
    final app = AppScope.of(context);
    final nav = AppNavScope.of(context);
    final project = app.current.project;
    if (project == null) return;
    final seriesId = project.seriesId;
    if (seriesId == null) {
      final made = await app.series.createFromProject(project.id);
      if (made != null) nav.go(AppRoute.series, id: made.id);
      return;
    }
    await app.series.updateSummaryFrom(seriesId, project.scriptText);
    final next = await app.series.addEpisode(seriesId);
    if (next != null && await app.current.open(next.id)) nav.go(AppRoute.script);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[app.render.view, app.current.view, app.series.view]),
      builder: (context, _) {
        final r = app.render.view.value;
        final path = r.resultPath;
        final project = app.current.project;
        return ScreenScaffold(
          title: l.previewTitle,
          body: ScreenList(children: <Widget>[
            if (path == null)
              SizedBox(height: 320, child: EmptyState(icon: AppIconAlias.play, title: l.previewNone))
            else
              FutureBuilder<Uri?>(
                future: app.media.uri(path),
                builder: (context, snapshot) {
                  final uri = snapshot.data;
                  return uri == null ? const Center(child: AppSpinner()) : VideoPreview(key: ValueKey<String>(path), uri: uri);
                },
              ),
            SizedBox(height: t.space.s16),
            if (path != null) ...<Widget>[
              SecondaryButton(label: l.previewShare, icon: AppIconAlias.share, onPressed: app.render.share),
              if (project != null)
                AppRow(label: l.reportTitle, leading: AppIconAlias.report, onTap: () => showReportSheet(context, report: app.report, kind: 'video', ref: project.id)),
              if (project != null)
                AppRow(label: project.seriesId == null ? l.previewMakeSeries : l.previewNextEpisode, leading: AppIconAlias.create, onTap: () => _series(context)),
            ],
            if (r.canExportFallback) SecondaryButton(label: l.renderExport, onPressed: app.render.exportFallback),
            if (r.error != null) ErrorState(error: r.error!),
            if (app.series.view.value.error != null) ErrorState(error: app.series.view.value.error!),
          ]),
          bottomBar: path == null ? null : BottomActionBar(primary: PrimaryButton(label: l.previewSave, icon: AppIconAlias.download, onPressed: () => _save(context))),
        );
      },
    );
  }
}
