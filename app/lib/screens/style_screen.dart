import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/style_preset.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/widgets/app_dialog.dart';
import 'package:videomilla/widgets/bottom_action_bar.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/style_picker_tile.dart';

/// The localized name of a style.
String styleName(AppLocalizations l, StyleId id) => switch (id) {
      StyleId.storybook => l.styleStorybook,
      StyleId.comic => l.styleComic,
      StyleId.flatVector => l.styleFlatVector,
      StyleId.watercolor => l.styleWatercolor,
      StyleId.inkNoir => l.styleInkNoir,
      StyleId.cinematic => l.styleCinematic,
      StyleId.photorealStory => l.stylePhotoreal,
      StyleId.realisticScenes => l.styleRealistic,
    };

/// Eight styles (blueprint F207).
class StyleScreen extends StatefulWidget {
  const StyleScreen({super.key});

  @override
  State<StyleScreen> createState() => _StyleScreenState();
}

class _StyleScreenState extends State<StyleScreen> {
  final Map<StyleId, StylePreset> _presets = <StyleId, StylePreset>{};
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    _load(AppScope.of(context));
  }

  // Palettes and pictures come from the bundled styles file; without it the tiles still work.
  Future<void> _load(AppProviders app) async {
    for (final id in StyleId.values) {
      try {
        final preset = await app.deps.styles(id);
        if (!mounted) return;
        setState(() => _presets[id] = preset);
      } on Object {
        // Keep the plain tile.
      }
    }
  }

  Future<void> _pick(StyleId id) async {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final change = await app.current.changeStyle(id);
    if (change != StyleChange.needsCopy || !mounted) return;
    final project = app.current.project;
    if (project == null) return;
    if (!await showAppConfirm(context, title: l.styleCopyTitle, message: l.styleCopyBody, confirmLabel: l.styleCopyConfirm, cancelLabel: l.actionCancel)) return;
    final copy = await app.projects.duplicate(project.id, keepPictures: false);
    if (copy != null && await app.current.open(copy.id)) await app.current.changeStyle(id);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    return ListenableBuilder(
      listenable: app.current.view,
      builder: (context, _) {
        final current = app.current.project?.styleId;
        return ScreenScaffold(
          title: l.styleTitle,
          body: ScreenList(children: <Widget>[
            for (final id in StyleId.values)
              Padding(
                padding: EdgeInsetsDirectional.only(bottom: t.space.s8),
                child: StylePickerTile(
                  preset: StylePreset(
                    id: id,
                    name: styleName(l, id),
                    styleText: '',
                    palette: _presets[id]?.palette ?? const <String>[],
                    allowsMinors: id.isCartoon,
                    peopleAllowed: id != StyleId.realisticScenes,
                  ),
                  anchor: (_presets[id]?.anchorAsset ?? '').isEmpty ? null : AssetImage(_presets[id]!.anchorAsset),
                  selected: id == current,
                  onTap: () => _pick(id),
                ),
              ),
          ]),
          bottomBar: BottomActionBar(primary: PrimaryButton(label: l.actionContinue, onPressed: () => AppNavScope.of(context).go(AppRoute.cast))),
        );
      },
    );
  }
}
