import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/models/series.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/widgets/app_card.dart';
import 'package:videomilla/widgets/app_dialog.dart';
import 'package:videomilla/widgets/app_row.dart';
import 'package:videomilla/widgets/app_snackbar.dart';
import 'package:videomilla/widgets/app_text_field.dart';
import 'package:videomilla/widgets/bottom_action_bar.dart';
import 'package:videomilla/widgets/empty_state.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/loading_indicator.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/section_header.dart';
import 'package:videomilla/widgets/sound_picker.dart';
import 'package:videomilla/widgets/video_preview.dart';

/// A series (blueprint F219): its bible, its episodes, a new one, and the free compile with one optional sound.
class SeriesScreen extends StatefulWidget {
  const SeriesScreen({super.key, required this.seriesId});

  final String seriesId;

  @override
  State<SeriesScreen> createState() => _SeriesScreenState();
}

class _SeriesScreenState extends State<SeriesScreen> {
  final TextEditingController _summary = TextEditingController();
  final TextEditingController _place = TextEditingController();
  bool _loaded = false;
  bool _filled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    final app = AppScope.of(context);
    app.series.load();
    app.projects.load();
  }

  @override
  void dispose() {
    _summary.dispose();
    _place.dispose();
    super.dispose();
  }

  Future<void> _newEpisode() async {
    final app = AppScope.of(context);
    final nav = AppNavScope.of(context);
    final next = await app.series.addEpisode(widget.seriesId);
    if (next != null && await app.current.open(next.id)) nav.go(AppRoute.script);
  }

  Future<void> _delete() async {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final nav = AppNavScope.of(context);
    if (!await showAppConfirm(context, title: l.seriesDelete, message: l.seriesDeleteBody, confirmLabel: l.actionDelete, cancelLabel: l.actionCancel, destructive: true)) return;
    await app.series.delete(widget.seriesId);
    nav.back();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    final nav = AppNavScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[app.series.view, app.projects.view, app.sound.view]),
      builder: (context, _) {
        final v = app.series.view.value;
        final Series? series = v.series.where((s) => s.id == widget.seriesId).firstOrNull;
        if (series == null) return ScreenScaffold(title: l.homeSeries, body: EmptyState(icon: AppIconAlias.play, title: l.seriesMissing));
        if (!_filled) {
          _filled = true;
          _summary.text = series.summary;
        }
        final compiled = v.compiledPath;
        final fraction = v.compileFraction;
        return ScreenScaffold(
          title: series.title,
          body: ScreenList(children: <Widget>[
            SectionHeader(l.castTitle),
            for (final c in series.characters) AppCard(label: c.name, value: c.outfit.isEmpty ? null : c.outfit),
            SectionHeader(l.seriesPlaces),
            for (final place in series.locations)
              AppRow(
                label: place.name,
                value: place.description,
                leading: AppIconAlias.delete,
                chevron: false,
                onTap: () => app.series.setLocations(series.id, <SeriesLocation>[for (final x in series.locations) if (x != place) x]),
              ),
            AppTextField(controller: _place, hint: l.seriesAddPlace, semanticLabel: l.seriesAddPlace, onSubmitted: (name) async {
              if (name.trim().isEmpty) return;
              await app.series.setLocations(series.id, <SeriesLocation>[...series.locations, SeriesLocation(name: name.trim(), description: '')]);
              _place.clear();
            }),
            SectionHeader(l.seriesSummary),
            AppTextField(controller: _summary, hint: l.seriesSummary, semanticLabel: l.seriesSummary, maxLines: 8),
            SecondaryButton(
              label: l.actionSave,
              onPressed: () async {
                final ok = await app.series.editSummary(series.id, _summary.text);
                if (context.mounted) showAppSnackbar(context, ok ? l.detailSaved : l.seriesSummaryLong, tone: ok ? SnackbarTone.success : SnackbarTone.error);
              },
            ),
            SectionHeader(l.seriesEpisodes(series.episodeIds.length)),
            for (final (index, id) in series.episodeIds.indexed)
              AppCard(
                label: l.seriesEpisode(index + 1),
                chevron: true,
                onTap: () async {
                  if (await app.current.open(id)) nav.go(AppRoute.scenes);
                },
              ),
            SectionHeader(l.seriesCompile),
            SoundPicker(provider: app.sound, playPreview: app.deps.soundPreview?.play, stopPreview: app.deps.soundPreview?.stop),
            if (fraction != null) AppProgressBar(value: fraction, semanticLabel: l.seriesCompile),
            SecondaryButton(label: l.seriesCompile, onPressed: v.busy || series.episodeIds.isEmpty ? null : () => app.series.compile(series.id, sound: app.sound.view.value.choice)),
            if (compiled != null) ...<Widget>[
              FutureBuilder<Uri?>(
                future: app.media.uri(compiled),
                builder: (context, snapshot) => snapshot.data == null ? const SizedBox.shrink() : VideoPreview(key: ValueKey<String>(compiled), uri: snapshot.data!),
              ),
              SecondaryButton(
                label: l.previewSave,
                onPressed: () async {
                  try {
                    await app.deps.services.files.saveToGallery(compiled);
                    if (context.mounted) showAppSnackbar(context, l.previewSaved, tone: SnackbarTone.success);
                  } on Object {
                    if (context.mounted) showAppSnackbar(context, l.previewSaveFailed, tone: SnackbarTone.error);
                  }
                },
              ),
            ],
            if (v.error != null) ErrorState(error: v.error!),
            SizedBox(height: t.space.s16),
            PrimaryButton(label: l.seriesDelete, tone: ButtonTone.destructive, onPressed: _delete),
          ]),
          bottomBar: BottomActionBar(primary: PrimaryButton(label: l.seriesNewEpisode, icon: AppIconAlias.create, onPressed: _newEpisode)),
        );
      },
    );
  }
}
