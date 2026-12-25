import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/widgets/app_text_field.dart';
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
        for (final (controller, hint) in <(TextEditingController, String)>[(_genre, l.briefGenre), (_tone, l.briefTone), (_setting, l.briefSetting), (_notes, l.briefNotes)])
          Padding(
            padding: EdgeInsetsDirectional.only(bottom: t.space.s8),
            child: AppTextField(controller: controller, hint: hint, semanticLabel: hint, onChanged: (_) => _emit()),
          ),
      ],
    );
  }
}
