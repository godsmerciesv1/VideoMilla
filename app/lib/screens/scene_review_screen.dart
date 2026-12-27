import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/screens/style_screen.dart';
import 'package:videomilla/widgets/app_card.dart';
import 'package:videomilla/widgets/app_sheet.dart';
import 'package:videomilla/widgets/app_slider.dart';
import 'package:videomilla/widgets/app_text_field.dart';
import 'package:videomilla/widgets/bottom_action_bar.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/section_header.dart';

/// Scenes and shots (blueprint F206): edit, add, delete and reorder before any picture is paid for.
class SceneReviewScreen extends StatefulWidget {
  const SceneReviewScreen({super.key});

  @override
  State<SceneReviewScreen> createState() => _SceneReviewScreenState();
}

class _SceneReviewScreenState extends State<SceneReviewScreen> {
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    final scenes = AppScope.of(context).scenes;
    if (scenes.view.value.scenes.isEmpty) scenes.load();
  }

  Future<void> _edit(Shot shot) {
    final app = AppScope.of(context);
    return showAppSheet<void>(context, semanticLabel: AppLocalizations.of(context).scenesEditShot, builder: (_) => _ShotEditor(app: app, shot: shot));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    return ListenableBuilder(
      listenable: app.scenes.view,
      builder: (context, _) {
        final v = app.scenes.view.value;
        final prompt = v.prompt;
        final free = v.freeRemaining;
        return ScreenScaffold(
          title: l.scenesTitle,
          body: ScreenList(children: <Widget>[
            if (prompt != null)
              AppCard(
                label: l.scenesMinorsTitle,
                highlighted: true,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                  Text(l.scenesMinorsTitle, style: t.text.title2),
                  SizedBox(height: t.space.s8),
                  Text(l.scenesMinorsBody, style: t.text.callout),
                  for (final style in prompt.allowedStyles) ...<Widget>[
                    SizedBox(height: t.space.s8),
                    PrimaryButton(label: l.scenesSwitchTo(styleName(l, style)), onPressed: () => app.scenes.chooseStyle(style)),
                  ],
                  SizedBox(height: t.space.s8),
                  SecondaryButton(label: l.scenesHideMinors, onPressed: app.scenes.hideMinors),
                ]),
              ),
            if (free != null) Text(l.assistFree(free), style: t.text.footnote),
            for (final (index, scene) in v.scenes.indexed) ...<Widget>[
              SectionHeader(scene.heading.isEmpty ? l.scenesScene(index + 1) : scene.heading),
              for (final shot in v.shotsOf(scene.id))
                Padding(
                  padding: EdgeInsetsDirectional.only(bottom: t.space.s8),
                  child: AppCard(label: shot.visual, value: shot.narration.isEmpty ? null : shot.narration, chevron: true, onTap: () => _edit(shot)),
                ),
              SecondaryButton(label: l.scenesAddShot, icon: AppIconAlias.create, onPressed: () => app.scenes.addShot(sceneId: scene.id, visual: l.scenesNewShot)),
            ],
            SizedBox(height: t.space.s16),
            SecondaryButton(label: l.scenesAddScene, onPressed: () => app.scenes.addScene('')),
            if (v.error != null) ErrorState(error: v.error!),
          ]),
          bottomBar: BottomActionBar(primary: PrimaryButton(label: l.actionContinue, onPressed: v.shots.isEmpty || prompt != null ? null : () => AppNavScope.of(context).go(AppRoute.style))),
        );
      },
    );
  }
}

class _ShotEditor extends StatefulWidget {
  const _ShotEditor({required this.app, required this.shot});

  final AppProviders app;
  final Shot shot;

  @override
  State<_ShotEditor> createState() => _ShotEditorState();
}

class _ShotEditorState extends State<_ShotEditor> {
  late final TextEditingController _visual = TextEditingController(text: widget.shot.visual);
  late final TextEditingController _narration = TextEditingController(text: widget.shot.narration);
  late int _seconds = (widget.shot.durationMs / 1000).round().clamp(3, 10);

  @override
  void dispose() {
    _visual.dispose();
    _narration.dispose();
    super.dispose();
  }

  Future<void> _move(int by) async {
    final shots = widget.app.scenes.view.value.shots;
    final i = shots.indexWhere((s) => s.id == widget.shot.id);
    final to = i + by;
    if (i < 0 || to < 0 || to >= shots.length) return;
    await widget.app.scenes.moveShot(widget.shot.id, to);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    final gap = SizedBox(height: t.space.s8);
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      Text(l.scenesEditShot, style: t.text.title1),
      gap,
      AppTextField(controller: _visual, hint: l.scenesVisual, semanticLabel: l.scenesVisual, maxLines: 4),
      gap,
      AppTextField(controller: _narration, hint: l.scenesNarration, semanticLabel: l.scenesNarration, maxLines: 4),
      gap,
      Text(l.scriptSeconds(_seconds), style: t.text.footnote),
      AppSlider(max: 7, value: _seconds - 3, semanticLabel: l.scriptSeconds(_seconds), valueLabel: '$_seconds', onChanged: (v) => setState(() => _seconds = v + 3)),
      Row(children: <Widget>[
        Expanded(child: SecondaryButton(label: l.scenesMoveUp, onPressed: () => _move(-1))),
        SizedBox(width: t.space.s8),
        Expanded(child: SecondaryButton(label: l.scenesMoveDown, onPressed: () => _move(1))),
      ]),
      gap,
      PrimaryButton(
        label: l.actionSave,
        onPressed: () async {
          await widget.app.scenes.editShot(widget.shot.id, narration: _narration.text, visual: _visual.text, durationMs: _seconds * 1000);
          if (context.mounted) Navigator.of(context).pop();
        },
      ),
      gap,
      PrimaryButton(
        label: l.actionDelete,
        tone: ButtonTone.destructive,
        onPressed: () async {
          await widget.app.scenes.deleteShot(widget.shot.id);
          if (context.mounted) Navigator.of(context).pop();
        },
      ),
    ]);
  }
}
