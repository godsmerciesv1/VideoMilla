import 'package:flutter/widgets.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_chip.dart';
import 'package:videomilla/widgets/app_text_field.dart';
import 'package:videomilla/widgets/pressable.dart';
import 'package:videomilla/widgets/section_header.dart';

/// The optional brief (blueprint F197). Blanks are filled in by the AI.
class BriefForm extends StatefulWidget {
  const BriefForm({super.key, required this.brief, required this.onChanged});

  final Brief brief;
  final ValueChanged<Brief> onChanged;

  @override
  State<BriefForm> createState() => _BriefFormState();
}

class _BriefFormState extends State<BriefForm> {
  /// Translations may separate suggestions with their own comma.
  static final RegExp _comma = RegExp('[,،、，]');
  late final TextEditingController _genre = TextEditingController(text: widget.brief.genre);
  late final TextEditingController _tone = TextEditingController(text: widget.brief.tone);
  late final TextEditingController _setting = TextEditingController(text: widget.brief.setting);
  late final TextEditingController _notes = TextEditingController(text: widget.brief.characterNotes);

  @override
  void dispose() {
    for (final c in <TextEditingController>[_genre, _tone, _setting, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  void _emit() => widget.onChanged(widget.brief.copyWith(genre: _genre.text, tone: _tone.text, setting: _setting.text, characterNotes: _notes.text));

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SectionHeader(l.briefTitle),
        for (final (controller, hint, ideas) in <(TextEditingController, String, String)>[
          (_genre, l.briefGenre, l.briefGenreIdeas),
          (_tone, l.briefTone, l.briefToneIdeas),
          (_setting, l.briefSetting, l.briefSettingIdeas),
          (_notes, l.briefNotes, l.briefNotesIdeas),
        ]) ...<Widget>[
          AppTextField(controller: controller, hint: hint, semanticLabel: hint, onChanged: (_) => _emit()),
          Padding(
            padding: EdgeInsetsDirectional.only(top: t.space.s4, bottom: t.space.s16),
            child: Wrap(
              spacing: t.space.s8,
              children: <Widget>[
                for (final idea in ideas.split(_comma).map((s) => s.trim()).where((s) => s.isNotEmpty))
                  Pressable(
                    label: '$hint: $idea',
                    onTap: () {
                      controller.text = idea;
                      _emit();
                    },
                    focusRadius: t.radii.chip,
                    builder: (context, pressed) => ConstrainedBox(
                      constraints: BoxConstraints(minHeight: t.space.minTarget),
                      child: Center(widthFactor: 1, child: AppChip(label: idea)),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
