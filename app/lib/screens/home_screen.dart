import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/providers/render_provider.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/screens/settings_screen.dart';
import 'package:videomilla/widgets/app_card.dart';
import 'package:videomilla/widgets/app_icon.dart';
import 'package:videomilla/widgets/app_row.dart';
import 'package:videomilla/widgets/app_sheet.dart';
import 'package:videomilla/widgets/balance_chip.dart';
import 'package:videomilla/widgets/bottom_action_bar.dart';
import 'package:videomilla/widgets/empty_state.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/sample_carousel.dart';
import 'package:videomilla/widgets/section_header.dart';
import 'package:videomilla/widgets/series_card.dart';

/// Home (blueprint F204): samples, series, projects and New video.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  /// A project's name, or its first words.
  static String titleOf(Project p, AppLocalizations l) {
    if (p.title.trim().isNotEmpty) return p.title.trim();
    final words = p.scriptText.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(6).join(' ');
    return words.isEmpty ? l.homeUntitled : words;
  }

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    // Read again every time Home is opened, so new and changed projects show.
    final app = AppScope.of(context);
    app.projects.load();
    app.series.load();
  }

  Future<void> _create(BuildContext context) async {
    final app = AppScope.of(context);
    final nav = AppNavScope.of(context);
    final project = await app.projects.create(language: app.locale.view.value.contentLanguage);
    final chosen = await app.deps.services.store.readMeta(captionDefaultKey);
    if (!await app.current.open(project.id)) return;
    final style = CaptionStyle.values.where((c) => c.name == chosen).firstOrNull;
    if (style != null) app.current.update((p) => p.copyWith(captionStyle: style));
    nav.go(AppRoute.script);
  }

  Future<void> _open(BuildContext context, String id) async {
    final app = AppScope.of(context);
    final nav = AppNavScope.of(context);
    if (!await app.current.open(id)) return;
    nav.go(app.current.project!.sceneIds.isEmpty ? AppRoute.script : AppRoute.scenes);
  }

  Future<void> _more(BuildContext context, Project p) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    return showAppSheet<void>(
      context,
      semanticLabel: l.homeMore,
      builder: (sheet) => Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
        AppRow(
          label: l.homeDuplicate,
          leading: AppIconAlias.create,
          chevron: false,
          onTap: () async {
            Navigator.of(sheet).pop();
            await app.projects.duplicate(p.id);
          },
        ),
        AppRow(
          label: l.actionDelete,
          leading: AppIconAlias.delete,
          chevron: false,
          destructive: true,
          onTap: () async {
            Navigator.of(sheet).pop();
            await app.projects.delete(p.id);
          },
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    final nav = AppNavScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[app.projects.view, app.series.view, app.wallet.view, app.render.view, app.narration.view]),
      builder: (context, _) {
        final projects = app.projects.view.value.projects;
        final series = app.series.view.value.series;
        final wallet = app.wallet.view.value.state;
        final stage = app.render.view.value.stage;
        final making = app.narration.view.value.busy || stage == RenderStage.checking || stage == RenderStage.rendering;
        // Back on the first screen closes the app. While a video is being made it only sends the app away.
        return PopScope<Object?>(
          canPop: !making,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) app.deps.services.renderHost.moveToBackground();
          },
          child: ScreenScaffold(
          title: l.appName,
          wordmark: true,
          canGoBack: false,
          actions: <Widget>[
            BalanceChip(balance: wallet.balance, owed: wallet.owed, loaded: !wallet.loading, onTap: () => nav.go(AppRoute.wallet)),
            AppIconButton(icon: AppIconAlias.settings, label: l.homeSettings, onTap: () => nav.go(AppRoute.settings)),
          ],
          body: ScreenList(children: <Widget>[
            SampleCarousel(provider: app.samples, onRemake: () => nav.go(AppRoute.script)),
            if (series.isNotEmpty) ...<Widget>[
              SectionHeader(l.homeSeries),
              for (final s in series)
                Padding(padding: EdgeInsetsDirectional.only(bottom: t.space.s8), child: SeriesCard(series: s, onTap: () => nav.go(AppRoute.series, id: s.id))),
            ],
            if (projects.isEmpty)
              SizedBox(height: 320, child: EmptyState(icon: AppIconAlias.create, title: l.homeEmptyTitle, subtitle: l.homeEmptyBody))
            else ...<Widget>[
              SectionHeader(l.homeProjects),
              for (final p in projects)
                Padding(
                  padding: EdgeInsetsDirectional.only(bottom: t.space.s8),
                  child: Row(children: <Widget>[
                    Expanded(child: AppCard(label: HomeScreen.titleOf(p, l), leading: AppIconAlias.play, onTap: () => _open(context, p.id))),
                    AppIconButton(icon: AppIconAlias.delete, label: l.homeMore, onTap: () => _more(context, p)),
                  ]),
                ),
            ],
          ]),
          bottomBar: BottomActionBar(primary: PrimaryButton(label: l.homeNew, icon: AppIconAlias.create, onPressed: () => _create(context))),
        ));
      },
    );
  }
}
