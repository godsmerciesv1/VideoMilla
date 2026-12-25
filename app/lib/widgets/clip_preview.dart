import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/core/models/clip.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/status_chip.dart';
import 'package:videomilla/widgets/video_preview.dart';
import 'package:videomilla/widgets/preview_player.dart';

/// One finished clip with Keep and Reject and what it cost (blueprint F201). [uri] is the playable address the
/// screen resolved from the clip's stored file.
class ClipPreview extends StatelessWidget {
  const ClipPreview({super.key, required this.clip, required this.uri, required this.credits, required this.onKeep, required this.onReject, this.createPlayer});

  final Clip clip;
  final Uri uri;
  final int credits;
  final VoidCallback onKeep;
  final VoidCallback onReject;
  final PreviewPlayer Function(Uri uri)? createPlayer;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        VideoPreview(uri: uri, createPlayer: createPlayer),
        SizedBox(height: t.space.s8),
        Row(children: <Widget>[
          StatusChip.clip(clip.state),
          SizedBox(width: t.space.s8),
          Expanded(child: Text(l.clipSpent(l.creditsCount(credits)), style: t.text.footnote)),
        ]),
        SizedBox(height: t.space.s8),
        Row(children: <Widget>[
          Expanded(child: SecondaryButton(label: l.clipReject, onPressed: clip.state == ClipState.rejected ? null : onReject)),
          SizedBox(width: t.space.s8),
          Expanded(child: PrimaryButton(label: l.clipKeep, onPressed: clip.state == ClipState.kept ? null : onKeep)),
        ]),
      ],
    );
  }
}
