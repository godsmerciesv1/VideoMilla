import 'package:flutter/widgets.dart';
import 'package:videomilla/core/models/sound_choice.dart';
import 'package:videomilla/core/providers/sound_provider.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/utils/formatters.dart';
import 'package:videomilla/widgets/app_icon.dart';
import 'package:videomilla/widgets/app_row.dart';
import 'package:videomilla/widgets/app_sheet.dart';
import 'package:videomilla/widgets/app_slider.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/loading_indicator.dart';
import 'package:videomilla/widgets/pressable.dart';
import 'package:videomilla/widgets/segmented_control.dart';

/// Plays a downloaded library track so the person can hear it before choosing. The screen supplies it (it needs an
/// audio player), and it is given the media reference the provider fetched.
typedef PreviewPlayback = Future<void> Function(String mediaRef);

/// The "Background sound" control on the Render step (blueprint F310): None, a library track or the person's own
/// file, then the volume. It costs nothing, nothing is uploaded, and the notice about audio rights is always shown.
class SoundPicker extends StatelessWidget {
  const SoundPicker({super.key, required this.provider, this.playPreview, this.stopPreview});

  final SoundProvider provider;
  final PreviewPlayback? playPreview;

  /// Called when the library closes, so a preview does not keep playing.
  final VoidCallback? stopPreview;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: provider.view,
      builder: (context, _) {
        final v = provider.view.value;
        final c = v.choice;
        SoundTrack? track;
        for (final x in v.tracks) {
          if (x.id == c.trackId) track = x;
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Semantics(header: true, child: Text(l.soundTitle, style: t.text.title2)),
            SizedBox(height: t.space.s8),
            SegmentedControl<SoundSource>(
              semanticLabel: l.soundTitle,
              selected: c.source,
              segments: <Segment<SoundSource>>[
                Segment<SoundSource>(value: SoundSource.none, label: l.soundNone),
                Segment<SoundSource>(value: SoundSource.library, label: l.soundLibrary, icon: AppIconAlias.music),
                Segment<SoundSource>(value: SoundSource.user, label: l.soundMyFile, icon: AppIconAlias.upload),
              ],
              onChanged: (s) {
                switch (s) {
                  case SoundSource.none:
                    provider.chooseNone();
                  case SoundSource.library:
                    showSoundLibrary(context, provider, playPreview: playPreview, stopPreview: stopPreview);
                  case SoundSource.user:
                    provider.chooseUserFile();
                }
              },
            ),
            if (c.source == SoundSource.library) AppRow(label: track?.title ?? (c.trackId ?? ''), value: _kind(l, track), leading: AppIconAlias.music, onTap: () => showSoundLibrary(context, provider, playPreview: playPreview, stopPreview: stopPreview)),
            if (c.source == SoundSource.user) AppRow(label: (c.userPath ?? '').split('/').last, leading: AppIconAlias.upload, chevron: false),
            Padding(padding: EdgeInsetsDirectional.only(top: t.space.s8, start: t.space.s8, end: t.space.s8), child: Text(l.soundRights, style: t.text.footnote)),
            if (c.source != SoundSource.none) ...<Widget>[
              SizedBox(height: t.space.s16),
              Row(children: <Widget>[Expanded(child: Text(l.soundVolume, style: t.text.title2)), Text(l.soundVolumeValue(c.volume), style: t.text.callout)]),
              AppSlider(max: 100, value: c.volume, onChanged: provider.setVolume, semanticLabel: l.soundVolume, valueLabel: '${c.volume}', pageStep: 10),
            ],
            if (v.error != null) ...<Widget>[SizedBox(height: t.space.s8), ErrorState(error: v.error!)],
          ],
        );
      },
    );
  }

  static String _kind(AppLocalizations l, SoundTrack? t) => (t != null && t.kind == 'ambient') ? l.soundKindAmbient : l.soundKindMusic;
}

/// The library sheet: every track with a preview button, its download progress, and a check on the chosen one.
/// Choosing a track downloads it the first time (a few megabytes) and then works offline.
Future<void> showSoundLibrary(BuildContext context, SoundProvider provider, {PreviewPlayback? playPreview, VoidCallback? stopPreview}) {
  if (!provider.view.value.libraryLoaded) provider.loadLibrary();
  return showAppSheet<void>(
    context,
    semanticLabel: AppLocalizations.of(context).soundTitle,
    builder: (sheet) => ListenableBuilder(
      listenable: provider.view,
      builder: (context, _) {
        final t = AppTheme.of(context);
        final l = AppLocalizations.of(context);
        final v = provider.view.value;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Semantics(header: true, child: Text(l.soundTitle, style: t.text.title1)),
            SizedBox(height: t.space.s8),
            if (!v.libraryLoaded)
              Padding(padding: EdgeInsetsDirectional.all(t.space.s24), child: const Center(child: AppSpinner()))
            else if (v.tracks.isEmpty)
              Padding(padding: EdgeInsetsDirectional.all(t.space.s16), child: Text(l.soundLibraryEmpty, style: t.text.callout))
            else
              for (final track in v.tracks)
                _TrackRow(
                  track: track,
                  selected: v.choice.source == SoundSource.library && v.choice.trackId == track.id,
                  progress: v.downloading[track.id],
                  cached: v.cached.contains(track.id),
                  onChoose: () async {
                    final ok = await provider.chooseTrack(track.id);
                    if (ok && sheet.mounted) Navigator.of(sheet).pop();
                  },
                  onPreview: () async {
                    final ok = await provider.preview(track.id);
                    final ref = provider.view.value.previewRef;
                    if (ok && ref != null && playPreview != null) await playPreview(ref);
                  },
                ),
            if (v.error != null) ...<Widget>[SizedBox(height: t.space.s8), ErrorState(error: v.error!)],
          ],
        );
      },
    ),
  ).whenComplete(() => stopPreview?.call());
}

class _TrackRow extends StatelessWidget {
  const _TrackRow({required this.track, required this.selected, required this.progress, required this.cached, required this.onChoose, required this.onPreview});

  final SoundTrack track;
  final bool selected;
  final double? progress;
  final bool cached;
  final VoidCallback onChoose;
  final VoidCallback onPreview;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    final kind = track.kind == 'ambient' ? l.soundKindAmbient : l.soundKindMusic;
    final detail = '$kind · ${formatDuration(Duration(seconds: track.seconds))}${cached ? ' · ${l.soundOnDevice}' : ''}';
    final downloading = progress != null;
    return Row(
      children: <Widget>[
        Expanded(
          child: Pressable(
            label: '${track.title}, $detail${selected ? ', ${l.soundSelected}' : ''}',
            selected: selected,
            onTap: downloading ? null : onChoose,
            style: PressStyle.tint,
            focusRadius: t.radii.tile,
            builder: (context, pressed) => Container(
              padding: EdgeInsetsDirectional.symmetric(horizontal: t.space.s8, vertical: t.space.s8),
              decoration: BoxDecoration(color: pressed ? t.colors.bgTertiary : null, borderRadius: BorderRadius.circular(t.radii.tile)),
              child: Row(
                children: <Widget>[
                  const AppIconTile(AppIconAlias.music),
                  SizedBox(width: t.space.s16),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: <Widget>[Text(track.title, style: t.text.title2), Text(detail, style: t.text.footnote)])),
                  if (downloading)
                    Text(l.soundVolumeValue((progress! * 100).round()), style: t.text.callout)
                  else if (selected)
                    AppIcon(AppIconAlias.check, color: t.colors.accent),
                ],
              ),
            ),
          ),
        ),
        AppIconButton(icon: AppIconAlias.play, label: '${l.soundPreview}: ${track.title}', onTap: downloading ? null : onPreview),
      ],
    );
  }
}
