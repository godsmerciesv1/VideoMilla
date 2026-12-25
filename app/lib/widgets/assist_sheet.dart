import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/core/providers/assist_provider.dart';
import 'package:videomilla/core/services/assist_service.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/widgets/app_row.dart';
import 'package:videomilla/widgets/app_sheet.dart';
import 'package:videomilla/widgets/app_text_field.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/segmented_control.dart';
import 'package:videomilla/widgets/sheet_parts.dart';

enum AssistTab { ideas, improve, character }

/// Idea brainstorm, script improver and character builder (blueprint F196). The free uses left are shown; once
/// they are used up, [confirmCost] is asked before each use.
Future<void> showAssistSheet(
  BuildContext context, {
  required AssistProvider assist,
  required Future<bool> Function(int cost) confirmCost,
  required ValueChanged<CharacterProfile> onCharacter,
  int cost = 1,
}) =>
    showAppSheet<void>(
      context,
      semanticLabel: AppLocalizations.of(context).assistTitle,
      builder: (_) => AssistSheetBody(assist: assist, confirmCost: confirmCost, onCharacter: onCharacter, cost: cost),
    );

class AssistSheetBody extends StatefulWidget {
  const AssistSheetBody({super.key, required this.assist, required this.confirmCost, required this.onCharacter, this.cost = 1});

  final AssistProvider assist;
  final Future<bool> Function(int cost) confirmCost;
  final ValueChanged<CharacterProfile> onCharacter;
  final int cost;

  @override
  State<AssistSheetBody> createState() => _AssistSheetBodyState();
}

class _AssistSheetBodyState extends State<AssistSheetBody> {
  AssistTab _tab = AssistTab.ideas;
  final TextEditingController _tone = TextEditingController();
  final TextEditingController _sentence = TextEditingController();

  @override
  void dispose() {
    _tone.dispose();
    _sentence.dispose();
    super.dispose();
  }

  Future<bool> _agreed() async => widget.assist.view.value.freeRemaining != 0 || await widget.confirmCost(widget.cost);

  Future<void> _improve(ScriptImprovement mode) async {
    final tone = _tone.text.trim();
    if (await _agreed()) await widget.assist.improve(mode, tone: mode == ScriptImprovement.changeTone && tone.isNotEmpty ? tone : null);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: widget.assist.view,
      builder: (context, _) {
        final v = widget.assist.view.value;
        final script = v.script;
        final character = v.character;
        final free = v.freeRemaining;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SheetTitle(l.assistTitle),
            SegmentedControl<AssistTab>(
              semanticLabel: l.assistTitle,
              selected: _tab,
              segments: <Segment<AssistTab>>[
                Segment<AssistTab>(value: AssistTab.ideas, label: l.assistIdeas),
                Segment<AssistTab>(value: AssistTab.improve, label: l.assistImprove),
                Segment<AssistTab>(value: AssistTab.character, label: l.assistCharacter),
              ],
              onChanged: (tab) => setState(() => _tab = tab),
            ),
            if (free != null) Padding(padding: EdgeInsetsDirectional.only(top: t.space.s8), child: Text(l.assistFree(free), style: t.text.footnote)),
            SizedBox(height: t.space.s16),
            ...switch (_tab) {
              AssistTab.ideas => <Widget>[
                  PrimaryButton(
                    label: l.assistGetIdeas,
                    loading: v.busy,
                    onPressed: v.busy
                        ? null
                        : () async {
                            if (await _agreed()) await widget.assist.brainstorm();
                          },
                  ),
                  for (final idea in v.ideas)
                    AppRow(
                      label: idea.title,
                      value: idea.line,
                      onTap: () {
                        widget.assist.useScript('${idea.title}. ${idea.line}');
                        Navigator.of(context).pop();
                      },
                    ),
                ],
              AssistTab.improve => <Widget>[
                  for (final (mode, label) in <(ScriptImprovement, String)>[
                    (ScriptImprovement.expand, l.assistExpand),
                    (ScriptImprovement.fitLength, l.assistFit),
                    (ScriptImprovement.simplify, l.assistSimplify),
                    (ScriptImprovement.changeTone, l.assistTone),
                  ]) ...<Widget>[
                    if (mode == ScriptImprovement.changeTone) AppTextField(controller: _tone, hint: l.assistToneHint, semanticLabel: l.assistToneHint),
                    SizedBox(height: t.space.s8),
                    SecondaryButton(label: label, onPressed: v.busy ? null : () => _improve(mode)),
                  ],
                  if (script != null) ...<Widget>[
                    SizedBox(height: t.space.s16),
                    Text(script, style: t.text.body),
                    SizedBox(height: t.space.s8),
                    PrimaryButton(
                      label: l.assistUse,
                      onPressed: () {
                        widget.assist.useScript(script);
                        Navigator.of(context).pop();
                      },
                    ),
                  ],
                ],
              AssistTab.character => <Widget>[
                  AppTextField(controller: _sentence, hint: l.assistCharacterHint, semanticLabel: l.assistCharacterHint, maxLines: 3),
                  SizedBox(height: t.space.s8),
                  PrimaryButton(
                    label: l.assistBuild,
                    loading: v.busy,
                    onPressed: v.busy
                        ? null
                        : () async {
                            final sentence = _sentence.text.trim();
                            if (sentence.isNotEmpty && await _agreed()) await widget.assist.buildCharacter(sentence);
                          },
                  ),
                  if (character != null) ...<Widget>[
                    SizedBox(height: t.space.s16),
                    Text(character.name, style: t.text.title2),
                    Text(<String>[character.build, character.hair, character.outfit].where((s) => s.isNotEmpty).join(', '), style: t.text.callout),
                    SizedBox(height: t.space.s8),
                    SecondaryButton(
                      label: l.assistAdd,
                      onPressed: () {
                        widget.onCharacter(character);
                        Navigator.of(context).pop();
                      },
                    ),
                  ],
                ],
            },
            if (v.error != null) ...<Widget>[SizedBox(height: t.space.s8), ErrorState(error: v.error!)],
          ],
        );
      },
    );
  }
}
