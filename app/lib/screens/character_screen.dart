import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/providers/character_provider.dart';
import 'package:videomilla/core/providers/reference_provider.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/screens/screen_actions.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/widgets/app_card.dart';
import 'package:videomilla/widgets/app_chip.dart';
import 'package:videomilla/widgets/app_icon.dart';
import 'package:videomilla/widgets/app_row.dart';
import 'package:videomilla/widgets/app_sheet.dart';
import 'package:videomilla/widgets/app_snackbar.dart';
import 'package:videomilla/widgets/app_text_field.dart';
import 'package:videomilla/widgets/bottom_action_bar.dart';
import 'package:videomilla/widgets/cartoon_me_sheet.dart';
import 'package:videomilla/widgets/character_sheet_grid.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/pressable.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/reference_warning.dart';
import 'package:videomilla/widgets/section_header.dart';

String ageName(AppLocalizations l, AgeBand band) => switch (band) {
      AgeBand.child => l.ageChild,
      AgeBand.teen => l.ageTeen,
      AgeBand.adult => l.ageAdult,
      AgeBand.mid => l.ageMid,
      AgeBand.elder => l.ageElder,
    };

/// The cast (blueprint F208): templates, profiles, voices, reference pictures and the four-portrait sheets.
class CharacterScreen extends StatefulWidget {
  const CharacterScreen({super.key});

  @override
  State<CharacterScreen> createState() => _CharacterScreenState();
}

class _CharacterScreenState extends State<CharacterScreen> {
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    final app = AppScope.of(context);
    app.characters.load();
    app.voice.load(app.current.project?.contentLanguage ?? 'en');
  }

  Future<void> _edit(CharacterProfile c) {
    final app = AppScope.of(context);
    return showAppSheet<void>(context, semanticLabel: AppLocalizations.of(context).castEdit, builder: (_) => _ProfileEditor(app: app, profile: c));
  }

  Future<void> _voice(String title, ValueChanged<String> onPick) {
    final app = AppScope.of(context);
    return showAppSheet<void>(
      context,
      semanticLabel: title,
      builder: (sheet) => ListenableBuilder(
        listenable: app.voice.view,
        builder: (context, _) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          for (final v in app.voice.view.value.voices.where((v) => !v.studio))
            AppRow(
              label: v.toneLabel.isEmpty ? v.id : v.toneLabel,
              chevron: false,
              onTap: () {
                onPick(v.id);
                Navigator.of(sheet).pop();
              },
            ),
        ]),
      ),
    );
  }

  Future<void> _addReference(CharacterProfile c) async {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final project = app.current.project;
    final raw = await app.pickers.pickPicture();
    if (raw == null || project == null || !mounted) return;
    app.references.load(c.referencePaths);
    if (!mounted) return;
    final outcome = await app.references.add(raw, projectId: project.id, confirmRights: () => showReferenceRights(context));
    if (outcome == ReferenceOutcome.added) {
      await app.characters.setReferences(c.id, <String>[for (final r in app.references.view.value.refs) r]);
    } else if (outcome != ReferenceOutcome.declined && mounted) {
      final message = switch (outcome) {
        ReferenceOutcome.faceFound => l.castRefFace,
        ReferenceOutcome.full => l.castRefFull,
        ReferenceOutcome.notAnImage => l.castRefNotImage,
        _ => l.castRefRefused,
      };
      showAppSnackbar(context, message, tone: SnackbarTone.error);
    }
  }

  Future<void> _draw(CharacterProfile c) async {
    final app = AppScope.of(context);
    if (!await confirmCost(context, app, AppLocalizations.of(context).castDraw, 4 * app.flags.creditCost('portrait'))) return;
    await app.characters.generateSheet(c.id);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[app.characters.view, app.current.view, app.flags.config]),
      builder: (context, _) {
        final v = app.characters.view.value;
        final project = app.current.project;
        final style = project?.styleId ?? StyleId.storybook;
        final noPeople = style == StyleId.realisticScenes;
        return ScreenScaffold(
          title: l.castTitle,
          body: ScreenList(children: <Widget>[
            if (noPeople)
              Text(l.castNoPeople, style: t.text.callout)
            else ...<Widget>[
              AppRow(label: l.castNarrator, leading: AppIconAlias.play, onTap: () => _voice(l.castNarrator, app.characters.setNarratorVoice)),
              Wrap(spacing: t.space.s8, runSpacing: t.space.s8, children: <Widget>[
                for (final template in app.characters.templatesFor(style))
                  Pressable(label: template.name, onTap: () => app.characters.add(templateId: template.id), builder: (_, _) => AppChip(label: template.name, icon: AppIconAlias.create)),
              ]),
              SizedBox(height: t.space.s8),
              SecondaryButton(label: l.castAdd, icon: AppIconAlias.create, onPressed: () => app.characters.add(name: l.castNewName, ageBand: AgeBand.adult)),
              if (app.flags.cartoonMeEnabled) ...<Widget>[
                SizedBox(height: t.space.s8),
                SecondaryButton(
                  label: l.selfTitle,
                  onPressed: () => showCartoonMeSheet(
                    context,
                    CartoonMeDeps(
                      characters: app.characters,
                      auth: app.auth,
                      flags: app.flags,
                      current: app.current,
                      pickPhoto: app.pickers.pickPicture,
                      prepare: app.deps.prepareReference,
                      confirmCost: (cost) => confirmCost(context, app, l.selfTitle, cost),
                      imageOf: app.media.image,
                      language: app.locale.view.value.contentLanguage,
                    ),
                  ),
                ),
              ],
              for (final c in v.characters) ...<Widget>[
                SectionHeader(c.name),
                AppCard(label: c.name, value: <String>[ageName(l, c.ageBand), c.hair, c.outfit].where((s) => s.isNotEmpty).join(' · '), chevron: true, onTap: () => _edit(c)),
                AppRow(label: l.castVoice, leading: AppIconAlias.play, onTap: () => _voice(l.castVoice, (id) => app.characters.assignVoice(c.id, id))),
                Wrap(spacing: t.space.s8, children: <Widget>[
                  for (final ref in c.referencePaths) _Thumb(image: app.media.image(ref), removeLabel: l.actionDelete, onRemove: () => app.characters.setReferences(c.id, <String>[for (final r in c.referencePaths) if (r != ref) r])),
                ]),
                AppRow(label: l.castAddReference, leading: AppIconAlias.create, onTap: () => _addReference(c)),
                if (c.portraitPaths.every((p) => p.isEmpty) && !(v.sheets[c.id]?.busy ?? false))
                  PrimaryButton(label: l.castDraw, onPressed: () => _draw(c))
                else
                  CharacterSheetGrid(
                    profile: c,
                    portraits: <PortraitSlot>[
                      for (var i = 0; i < CharacterProvider.portraitCount; i++) _slot(app, c, i, v.sheets[c.id]),
                    ],
                    onRegenerate: (i) async {
                      if (await confirmCost(context, app, l.castDraw, app.flags.creditCost('portrait'))) await app.characters.regeneratePortrait(c.id, i);
                    },
                    onApprove: () => app.characters.approve(c.id),
                  ),
              ],
              if (v.error != null) ErrorState(error: v.error!),
            ],
          ]),
          bottomBar: BottomActionBar(primary: PrimaryButton(label: l.actionContinue, onPressed: () => AppNavScope.of(context).go(AppRoute.shots))),
        );
      },
    );
  }

  PortraitSlot _slot(AppProviders app, CharacterProfile c, int i, SheetState? sheet) {
    final ref = i < c.portraitPaths.length ? c.portraitPaths[i] : '';
    final busy = sheet?.pending.contains(i) ?? false;
    // A redrawn portrait keeps its file name, so the old picture is forgotten while the new one is made.
    if (busy) app.media.evict(ref);
    return PortraitSlot(image: busy ? null : app.media.image(ref), busy: busy, failed: sheet?.failed.containsKey(i) ?? false);
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.image, required this.removeLabel, required this.onRemove});

  final ImageProvider? image;
  final String removeLabel;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final picture = image;
    return Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
      SizedBox(width: 56, height: 56, child: picture == null ? null : Image(image: picture, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink())),
      AppIconButton(icon: AppIconAlias.close, label: removeLabel, onTap: onRemove),
    ]);
  }
}

class _ProfileEditor extends StatefulWidget {
  const _ProfileEditor({required this.app, required this.profile});

  final AppProviders app;
  final CharacterProfile profile;

  @override
  State<_ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<_ProfileEditor> {
  late AgeBand _age = widget.profile.ageBand;
  late final TextEditingController _name = TextEditingController(text: widget.profile.name);
  late final TextEditingController _build = TextEditingController(text: widget.profile.build);
  late final TextEditingController _skin = TextEditingController(text: widget.profile.skinTone);
  late final TextEditingController _hair = TextEditingController(text: widget.profile.hair);
  late final TextEditingController _outfit = TextEditingController(text: widget.profile.outfit);
  late final TextEditingController _signature = TextEditingController(text: widget.profile.signature);

  @override
  void dispose() {
    for (final c in <TextEditingController>[_name, _build, _skin, _hair, _outfit, _signature]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _choices(List<String> options, TextEditingController into) => Wrap(spacing: AppTheme.of(context).space.s8, children: <Widget>[
        for (final o in options)
          Pressable(label: o, selected: into.text == o, onTap: () => setState(() => into.text = o), builder: (_, _) => AppChip(label: o, tone: into.text == o ? ChipTone.accent : ChipTone.neutral)),
      ]);

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    final gap = SizedBox(height: t.space.s8);
    Widget field(TextEditingController c, String hint) => Padding(padding: EdgeInsetsDirectional.only(bottom: t.space.s8), child: AppTextField(controller: c, hint: hint, semanticLabel: hint));
    final bands = <AgeBand>[for (final b in AgeBand.values) if (!b.isMinor || (widget.app.current.project?.styleId.isCartoon ?? false)) b];
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      Text(l.castEdit, style: t.text.title1),
      gap,
      field(_name, l.castName),
      Wrap(spacing: t.space.s8, children: <Widget>[
        for (final b in bands)
          Pressable(label: ageName(l, b), selected: _age == b, onTap: () => setState(() => _age = b), builder: (_, _) => AppChip(label: ageName(l, b), tone: _age == b ? ChipTone.accent : ChipTone.neutral)),
      ]),
      gap,
      _choices(<String>[l.skinVeryLight, l.skinLight, l.skinMedium, l.skinTan, l.skinBrown, l.skinDark], _skin),
      field(_skin, l.castSkin),
      _choices(<String>[l.hairBlack, l.hairBrown, l.hairBlonde, l.hairRed, l.hairGrey, l.hairNone], _hair),
      field(_hair, l.castHair),
      field(_build, l.castBuild),
      field(_outfit, l.castOutfit),
      field(_signature, l.castSignature),
      PrimaryButton(
        label: l.actionSave,
        onPressed: () async {
          await widget.app.characters.update(widget.profile.id, name: _name.text, ageBand: _age, build: _build.text, skinTone: _skin.text, hair: _hair.text, outfit: _outfit.text, signature: _signature.text);
          if (context.mounted) Navigator.of(context).pop();
        },
      ),
      gap,
      PrimaryButton(
        label: l.actionDelete,
        tone: ButtonTone.destructive,
        onPressed: () async {
          await widget.app.characters.remove(widget.profile.id);
          if (context.mounted) Navigator.of(context).pop();
        },
      ),
    ]);
  }
}
