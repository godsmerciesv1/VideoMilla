import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/screen_actions.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/widgets/app_row.dart';
import 'package:videomilla/widgets/app_snackbar.dart';
import 'package:videomilla/widgets/app_text_field.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/loading_indicator.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/report_sheet.dart';

/// One shot (blueprint F210): its picture, words, redrawing and reporting.
class ShotDetailScreen extends StatefulWidget {
  const ShotDetailScreen({super.key, required this.shotId});

  final String shotId;

  @override
  State<ShotDetailScreen> createState() => _ShotDetailScreenState();
}

class _ShotDetailScreenState extends State<ShotDetailScreen> {
  final TextEditingController _visual = TextEditingController();
  final TextEditingController _narration = TextEditingController();
  bool _filled = false;
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    final board = AppScope.of(context).shotBoard;
    if (board.shot(widget.shotId) == null) board.load();
  }

  @override
  void dispose() {
    _visual.dispose();
    _narration.dispose();
    super.dispose();
  }

  Future<void> _redraw() async {
    final app = AppScope.of(context);
    if (!await confirmCost(context, app, AppLocalizations.of(context).detailRedraw, app.shotBoard.pictureCost)) return;
    await app.shotBoard.regenerate(widget.shotId);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    return ListenableBuilder(
      listenable: app.shotBoard.view,
      builder: (context, _) {
        final shot = app.shotBoard.shot(widget.shotId);
        if (shot == null) return ScreenScaffold(title: l.detailTitle, body: const Center(child: AppSpinner()));
        if (!_filled) {
          _filled = true;
          _visual.text = shot.visual;
          _narration.text = shot.narration;
        }
        final busy = shot.state == ShotState.reserved || shot.state == ShotState.generating;
        if (busy) app.media.evict(shot.imagePath);
        final picture = busy ? null : app.media.image(shot.imagePath);
        final error = app.shotBoard.view.value.errors[shot.id];
        final gap = SizedBox(height: t.space.s8);
        return ScreenScaffold(
          title: l.detailTitle,
          body: ScreenList(children: <Widget>[
            if (busy) const Center(child: AppSpinner()) else if (picture != null) Image(image: picture, height: 360, fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox.shrink()),
            gap,
            AppTextField(controller: _narration, hint: l.scenesNarration, semanticLabel: l.scenesNarration, maxLines: 4),
            gap,
            SecondaryButton(
              label: l.detailSaveNarration,
              onPressed: () async {
                await app.shotBoard.editNarration(shot.id, _narration.text);
                if (context.mounted) showAppSnackbar(context, l.detailSaved, tone: SnackbarTone.success);
              },
            ),
            gap,
            AppTextField(controller: _visual, hint: l.scenesVisual, semanticLabel: l.scenesVisual, maxLines: 4),
            gap,
            SecondaryButton(
              label: l.detailSaveVisual,
              onPressed: () async {
                await app.shotBoard.editVisual(shot.id, _visual.text);
                if (context.mounted) showAppSnackbar(context, l.detailRedrawHint, tone: SnackbarTone.info);
              },
            ),
            gap,
            PrimaryButton(label: l.detailRedraw, loading: busy, onPressed: busy ? null : _redraw),
            gap,
            if (shot.approved)
              SecondaryButton(label: l.detailUnapprove, onPressed: () => app.shotBoard.unapprove(shot.id))
            else if (shot.hasImage)
              SecondaryButton(label: l.boardApprove, onPressed: () => app.shotBoard.approve(shot.id)),
            AppRow(label: l.reportTitle, leading: AppIconAlias.report, onTap: () => showReportSheet(context, report: app.report, kind: 'picture', ref: shot.id)),
            if (error != null) ErrorState(error: error),
          ]),
        );
      },
    );
  }
}
