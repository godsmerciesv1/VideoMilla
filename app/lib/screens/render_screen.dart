import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/providers/render_provider.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/screens/screen_actions.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/widgets/app_row.dart';
import 'package:videomilla/widgets/app_sheet.dart';
import 'package:videomilla/widgets/app_switch.dart';
import 'package:videomilla/widgets/bottom_action_bar.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/loading_indicator.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/segmented_control.dart';
import 'package:videomilla/widgets/sound_picker.dart';

/// Voice, captions, background sound and the render itself (blueprint F212). The work belongs to the providers, so
/// leaving this screen does not stop it, and coming back shows its progress.
class RenderScreen extends StatefulWidget {
  const RenderScreen({super.key});

  @override
  State<RenderScreen> createState() => _RenderScreenState();
}

class _RenderScreenState extends State<RenderScreen> {
  bool _loaded = false;
  int _seconds = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    final app = AppScope.of(context);
    app.voice.load(app.current.project?.contentLanguage ?? 'en');
    app.narration.videoSeconds().then((s) {
      if (mounted) setState(() => _seconds = s);
    });
  }

  Future<void> _make() async {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final studio = app.voice.view.value.studio;
    if (studio && !await confirmCost(context, app, l.renderStudio, app.voice.studioCredits(_seconds))) return;
    await app.narration.makeVideo(app.render, studio: studio, sound: app.sound.view.value.choice);
  }

  Future<void> _voices() {
    final app = AppScope.of(context);
    return showAppSheet<void>(
      context,
      semanticLabel: AppLocalizations.of(context).castNarrator,
      builder: (sheet) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        for (final v in app.voice.view.value.voices.where((v) => v.studio == app.voice.view.value.studio))
          AppRow(
            label: v.toneLabel.isEmpty ? v.id : v.toneLabel,
            chevron: false,
            onTap: () {
              app.voice.setNarrator(v.id);
              Navigator.of(sheet).pop();
            },
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    final nav = AppNavScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[app.render.view, app.narration.view, app.voice.view, app.current.view]),
      builder: (context, _) {
        final r = app.render.view.value;
        final n = app.narration.view.value;
        final project = app.current.project;
        final working = n.busy || r.stage == RenderStage.checking || r.stage == RenderStage.rendering;
        final done = r.stage == RenderStage.done;
        final hasStudio = app.voice.view.value.voices.any((v) => v.studio);
        return ScreenScaffold(
          title: l.renderTitle,
          body: ScreenList(children: <Widget>[
            if (working) ...<Widget>[
              Semantics(liveRegion: true, child: Text(n.busy ? l.renderVoices(n.done, n.total) : l.renderPercent((r.fraction * 100).round()), style: t.text.title2)),
              SizedBox(height: t.space.s8),
              AppProgressBar(value: n.busy ? (n.total == 0 ? null : n.done / n.total) : r.fraction, semanticLabel: l.renderTitle),
              SizedBox(height: t.space.s8),
              Text(kIsWeb ? l.renderKeepTab : l.renderKeepsGoing, style: t.text.callout),
              if (!n.busy) SecondaryButton(label: l.actionCancel, onPressed: app.render.cancel),
            ] else ...<Widget>[
              AppRow(label: l.castNarrator, leading: AppIconAlias.play, onTap: _voices),
              if (hasStudio)
                Row(children: <Widget>[
                  Expanded(child: Text('${l.renderStudio} · ${l.creditsCount(app.voice.studioCredits(_seconds))}', style: t.text.title2)),
                  AppSwitch(value: app.voice.view.value.studio, onChanged: app.voice.setStudio, label: l.renderStudio),
                ]),
              if (project != null) ...<Widget>[
                Row(children: <Widget>[
                  Expanded(child: Text(l.scriptCaptions, style: t.text.title2)),
                  AppSwitch(value: project.captionsOn, onChanged: (on) => app.current.update((x) => x.copyWith(captionsOn: on)), label: l.scriptCaptions),
                ]),
                if (project.captionsOn) SegmentedControl<CaptionStyle>(
                  semanticLabel: l.scriptCaptions,
                  selected: project.captionStyle,
                  segments: <Segment<CaptionStyle>>[
                    Segment<CaptionStyle>(value: CaptionStyle.bold, label: l.captionBold),
                    Segment<CaptionStyle>(value: CaptionStyle.clean, label: l.captionClean),
                    Segment<CaptionStyle>(value: CaptionStyle.outline, label: l.captionOutline),
                  ],
                  onChanged: (c) => app.current.update((x) => x.copyWith(captionStyle: c)),
                ),
              ],
              SoundPicker(provider: app.sound, playPreview: app.deps.soundPreview?.play, stopPreview: app.deps.soundPreview?.stop),
              if (done) Text(l.renderDone, style: t.text.title2),
              if (r.timedOut) Text(l.renderTimedOut, style: t.text.callout),
              if (n.error != null) ErrorState(error: n.error!),
              if (r.error != null) ErrorState(error: r.error!),
              if (r.stage == RenderStage.failed || r.stage == RenderStage.unsupported)
                SecondaryButton(label: l.renderExport, onPressed: app.render.exportFallback),
            ],
          ]),
          bottomBar: BottomActionBar(
            primary: done
                ? PrimaryButton(label: l.renderWatch, onPressed: () => nav.go(AppRoute.preview))
                : PrimaryButton(label: l.renderMake, loading: working, onPressed: working ? null : _make),
            secondary: done ? SecondaryButton(label: l.renderAgain, onPressed: _make) : null,
          ),
        );
      },
    );
  }
}
