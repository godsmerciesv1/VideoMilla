import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/config/app_constants.dart';
import 'package:videomilla/core/config/language_names.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/script_input.dart';
import 'package:videomilla/core/services/assist_service.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/screens/screen_actions.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/widgets/app_row.dart';
import 'package:videomilla/widgets/app_slider.dart';
import 'package:videomilla/widgets/app_snackbar.dart';
import 'package:videomilla/widgets/app_text_field.dart';
import 'package:videomilla/widgets/assist_sheet.dart';
import 'package:videomilla/widgets/bottom_action_bar.dart';
import 'package:videomilla/widgets/brief_form.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/language_sheet.dart';
import 'package:videomilla/widgets/pack_sheet.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/reference_warning.dart';
import 'package:videomilla/widgets/section_header.dart';
import 'package:videomilla/widgets/segmented_control.dart';

/// The script and its settings (blueprint F205).
class ScriptScreen extends StatefulWidget {
  const ScriptScreen({super.key});

  @override
  State<ScriptScreen> createState() => _ScriptScreenState();
}

class _ScriptScreenState extends State<ScriptScreen> {
  final TextEditingController _text = TextEditingController();
  AppProviders? _app;

  static const List<int> _presets = <int>[15, 30, 60, 90];
  static const int _ideaWords = 5;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_app != null) return;
    _app = AppScope.of(context);
    _sync();
    _app!.current.view.addListener(_sync);
  }

  // The AI helpers change the project's script from outside this field.
  void _sync() {
    final script = _app!.current.project?.scriptText;
    if (script != null && script != _text.text) _text.text = script;
  }

  @override
  void dispose() {
    _app?.current.view.removeListener(_sync);
    _text.dispose();
    super.dispose();
  }

  int _words(Project p) => ScriptInput(kind: ScriptKind.script, text: _text.text, language: p.contentLanguage).wordCount;

  Future<void> _import() async {
    final app = _app!;
    final l = AppLocalizations.of(context);
    try {
      final text = await app.pickers.pickTextFile();
      if (text != null) app.current.update((p) => p.copyWith(scriptText: text));
    } on Object {
      if (mounted) showAppSnackbar(context, l.scriptImportFailed, tone: SnackbarTone.error);
    }
  }

  Future<void> _fromIdea() async {
    final app = _app!;
    final l = AppLocalizations.of(context);
    if (!app.wallet.view.value.state.everPurchased) return _packs();
    if (app.assist.view.value.freeRemaining == 0 && !await confirmCost(context, app, l.scriptFromIdea, 1)) return;
    final script = await app.assist.improve(ScriptImprovement.expand);
    if (script != null) app.assist.useScript(script);
  }

  Future<void> _fromPicture() async {
    final app = _app!;
    final l = AppLocalizations.of(context);
    if (!app.wallet.view.value.state.everPurchased) return _packs();
    if (app.assist.view.value.freeRemaining == 0 && !await confirmCost(context, app, l.scriptFromPicture, 1)) return;
    final raw = await app.pickers.pickPicture();
    if (raw == null || !mounted) return;
    await app.assist.draftFromPicture(raw, prepare: app.deps.prepareReference, confirmRights: () => showReferenceRights(context));
    if (!mounted) return;
    final refusal = switch (app.assist.view.value.error?.detail) {
      'picture_face' => l.castRefFace,
      'picture_explicit' => l.castRefRefused,
      'invalid_image' => l.castRefNotImage,
      _ => null,
    };
    if (refusal != null) showAppSnackbar(context, refusal, tone: SnackbarTone.error);
  }

  Future<void> _packs() {
    final app = _app!;
    return showPackSheet(context, purchase: app.purchase, wallet: app.wallet, auth: app.auth, flags: app.flags, language: app.locale.view.value.contentLanguage);
  }

  Future<void> _analyze() async {
    final app = _app!;
    final l = AppLocalizations.of(context);
    final nav = AppNavScope.of(context);
    if (!app.wallet.view.value.state.everPurchased) return _packs();
    if (app.scenes.view.value.freeRemaining == 0 && !await confirmCost(context, app, l.scriptAnalyze, app.flags.creditCost('analysis'))) return;
    await app.current.flush();
    final outcome = await app.scenes.analyze(_text.text);
    if (!mounted) return;
    if (outcome.name == 'done' || outcome.name == 'needsStyleChoice') {
      nav.go(AppRoute.scenes);
    } else if (outcome.name == 'scriptTooShort' || outcome.name == 'scriptTooLong') {
      showAppSnackbar(context, l.scriptWordRange(AppConstants.minWords, AppConstants.maxWords), tone: SnackbarTone.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[app.current.view, app.scenes.view, app.assist.view]),
      builder: (context, _) {
        final p = app.current.project;
        if (p == null) return ScreenScaffold(title: l.scriptTitle, body: const SizedBox.shrink());
        final words = _words(p);
        final ready = words >= AppConstants.minWords && words <= AppConstants.maxWords;
        final custom = !_presets.contains(p.targetLengthS);
        final busy = app.scenes.view.value.analyzing;
        return ScreenScaffold(
          title: l.scriptTitle,
          body: ScreenList(children: <Widget>[
            AppTextField(
              controller: _text,
              hint: l.scriptHint,
              semanticLabel: l.scriptTitle,
              minLines: 6,
              maxLines: 14,
              onChanged: (value) {
                app.current.update((x) => x.copyWith(scriptText: value));
                setState(() {});
              },
            ),
            SizedBox(height: t.space.s4),
            Text(l.scriptCount(words, (words / 2.5).ceil()), style: t.text.footnote),
            if (!ready) Text(l.scriptWordRange(AppConstants.minWords, AppConstants.maxWords), style: t.text.footnote.copyWith(color: t.colors.warning)),
            if (words >= _ideaWords && words < AppConstants.minWords) ...<Widget>[
              SizedBox(height: t.space.s8),
              SecondaryButton(label: l.scriptFromIdea, onPressed: app.assist.view.value.busy ? null : _fromIdea),
            ],
            AppRow(label: l.scriptFromPicture, leading: AppIconAlias.create, onTap: _fromPicture),
            AppRow(label: l.scriptImport, leading: AppIconAlias.download, onTap: _import),
            AppRow(
              label: l.assistTitle,
              leading: AppIconAlias.animate,
              onTap: () => showAssistSheet(
                context,
                assist: app.assist,
                confirmCost: (cost) => confirmCost(context, app, l.assistTitle, cost),
                onCharacter: (c) async {
                  final added = await app.characters.add(name: c.name, ageBand: c.ageBand);
                  if (added != null) await app.characters.update(added.id, build: c.build, hair: c.hair, skinTone: c.skinTone, outfit: c.outfit, signature: c.signature, expressions: c.expressions);
                },
              ),
            ),
            AppRow(
              label: l.languageTitle,
              leading: AppIconAlias.language,
              value: languageNames[p.contentLanguage],
              onTap: () async {
                await showLanguageSheet(context, locale: app.locale, enabled: app.flags.config.value.languagesEnabled);
                app.current.update((x) => x.copyWith(contentLanguage: app.locale.view.value.contentLanguage));
              },
            ),
            SectionHeader(l.scriptShape),
            SegmentedControl<AspectOption>(
              semanticLabel: l.scriptShape,
              selected: p.aspect,
              segments: <Segment<AspectOption>>[
                Segment<AspectOption>(value: AspectOption.portrait, label: l.scriptPortrait),
                Segment<AspectOption>(value: AspectOption.landscape, label: l.scriptLandscape),
              ],
              onChanged: p.aspectLocked ? null : (a) => app.current.update((x) => x.copyWith(aspect: a)),
            ),
            SectionHeader(l.scriptLength(p.targetLengthS)),
            SegmentedControl<int>(
              semanticLabel: l.scriptLength(p.targetLengthS),
              selected: custom ? 0 : p.targetLengthS,
              segments: <Segment<int>>[
                for (final s in _presets.take(3)) Segment<int>(value: s, label: l.scriptSeconds(s)),
                Segment<int>(value: custom ? 0 : 90, label: custom ? l.scriptCustom : l.scriptSeconds(90)),
              ],
              onChanged: (s) {
                if (s > 0) app.current.update((x) => x.copyWith(targetLengthS: s));
              },
            ),
            AppSlider(
              max: AppConstants.maxLengthSeconds - AppConstants.minLengthSeconds,
              value: p.targetLengthS - AppConstants.minLengthSeconds,
              semanticLabel: l.scriptLength(p.targetLengthS),
              valueLabel: '${p.targetLengthS}',
              pageStep: 10,
              onChanged: (v) => app.current.update((x) => x.copyWith(targetLengthS: v + AppConstants.minLengthSeconds)),
            ),
            SectionHeader(l.scriptCaptions),
            SegmentedControl<CaptionStyle>(
              semanticLabel: l.scriptCaptions,
              selected: p.captionStyle,
              segments: <Segment<CaptionStyle>>[
                Segment<CaptionStyle>(value: CaptionStyle.bold, label: l.captionBold),
                Segment<CaptionStyle>(value: CaptionStyle.clean, label: l.captionClean),
                Segment<CaptionStyle>(value: CaptionStyle.outline, label: l.captionOutline),
              ],
              onChanged: (c) => app.current.update((x) => x.copyWith(captionStyle: c)),
            ),
            BriefForm(key: ValueKey<String>(p.id), brief: p.brief, onChanged: (b) => app.current.update((x) => x.copyWith(brief: b))),
            if (app.scenes.view.value.error != null) ErrorState(error: app.scenes.view.value.error!),
            if (app.assist.view.value.error != null) ErrorState(error: app.assist.view.value.error!),
          ]),
          bottomBar: BottomActionBar(primary: PrimaryButton(label: l.scriptAnalyze, loading: busy, onPressed: ready && !busy ? _analyze : null)),
        );
      },
    );
  }
}
