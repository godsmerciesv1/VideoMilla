import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/providers/shot_board_provider.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/screens/screen_actions.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/widgets/app_snackbar.dart';
import 'package:videomilla/widgets/bottom_action_bar.dart';
import 'package:videomilla/widgets/empty_state.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/shot_card.dart';

/// The grid of shots (blueprint F209). The summary stays in place; only the grid scrolls.
class ShotBoardScreen extends StatefulWidget {
  const ShotBoardScreen({super.key});

  @override
  State<ShotBoardScreen> createState() => _ShotBoardScreenState();
}

class _ShotBoardScreenState extends State<ShotBoardScreen> {
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    final app = AppScope.of(context);
    app.characters.load();
    app.shotBoard.load();
  }

  static bool _busy(Shot s) => s.state == ShotState.reserved || s.state == ShotState.generating;

  Future<void> _makeAll(List<Shot> missing) async {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    if (!await confirmCost(context, app, l.boardMakeAll, missing.length * app.shotBoard.pictureCost)) return;
    for (final s in missing) {
      if (await app.shotBoard.generate(s.id) == PictureStart.needsApprovedCast) {
        if (mounted) showAppSnackbar(context, l.boardNeedsCast, tone: SnackbarTone.error);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    final nav = AppNavScope.of(context);
    return ListenableBuilder(
      listenable: app.shotBoard.view,
      builder: (context, _) {
        final shots = app.shotBoard.view.value.shots;
        final summary = app.shotBoard.summary;
        final missing = <Shot>[for (final s in shots) if (!s.hasImage && !_busy(s)) s];
        final working = shots.any(_busy);
        final allApproved = shots.isNotEmpty && summary.approved == summary.total;
        final aspect = app.current.project?.aspect ?? AspectOption.portrait;
        return ScreenScaffold(
          title: l.boardTitle,
          body: shots.isEmpty
              ? EmptyState(icon: AppIconAlias.create, title: l.boardEmpty)
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                  Padding(padding: EdgeInsetsDirectional.all(t.space.s16), child: Text(l.boardSummary(summary.total, summary.approved, summary.creditsToGenerate), style: t.text.title2)),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final columns = box.maxWidth >= 900 ? 4 : (box.maxWidth >= 600 ? 3 : 2);
                        final gap = t.space.s8;
                        final width = (box.maxWidth - t.space.s16 * 2 - gap * (columns - 1)) / columns;
                        return SingleChildScrollView(
                          padding: EdgeInsetsDirectional.symmetric(horizontal: t.space.s16),
                          child: Wrap(spacing: gap, runSpacing: gap, children: <Widget>[
                            for (final shot in shots) SizedBox(width: width, child: _tile(app, l, shot, aspect, nav)),
                          ]),
                        );
                      },
                    ),
                  ),
                ]),
          bottomBar: BottomActionBar(
            primary: missing.isNotEmpty
                ? PrimaryButton(label: l.boardMakeAll, onPressed: () => _makeAll(missing))
                : allApproved
                    ? PrimaryButton(label: l.boardAnimate, onPressed: () => nav.go(AppRoute.animate))
                    : PrimaryButton(label: l.boardApproveAll, loading: working, onPressed: working || shots.isEmpty ? null : app.shotBoard.approveAll),
          ),
        );
      },
    );
  }

  Widget _tile(AppProviders app, AppLocalizations l, Shot shot, AspectOption aspect, AppNav nav) {
    if (_busy(shot)) app.media.evict(shot.imagePath);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      ShotCard(shot: shot, aspect: aspect, thumbnail: _busy(shot) ? null : app.media.image(shot.imagePath), onTap: () => nav.go(AppRoute.shotDetail, id: shot.id)),
      if (shot.hasImage && !shot.approved && !_busy(shot)) SecondaryButton(label: l.boardApprove, onPressed: () => app.shotBoard.approve(shot.id)),
    ]);
  }
}
