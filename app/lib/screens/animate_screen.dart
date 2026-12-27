import 'package:flutter/widgets.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/models/clip.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/providers/animate_provider.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/screens/screen_actions.dart';
import 'package:videomilla/screens/screen_scaffold.dart';
import 'package:videomilla/widgets/animate_strip.dart';
import 'package:videomilla/widgets/animate_warning_card.dart';
import 'package:videomilla/widgets/app_slider.dart';
import 'package:videomilla/widgets/app_snackbar.dart';
import 'package:videomilla/widgets/bottom_action_bar.dart';
import 'package:videomilla/widgets/clip_preview.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/loading_indicator.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/section_header.dart';

/// Choosing what moves (blueprint F211): the strip, the slider, the warning, then the clips to keep or reject.
class AnimateScreen extends StatefulWidget {
  const AnimateScreen({super.key});

  @override
  State<AnimateScreen> createState() => _AnimateScreenState();
}

class _AnimateScreenState extends State<AnimateScreen> {
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    AppScope.of(context).animate.load();
  }

  Future<void> _submit() async {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final nav = AppNavScope.of(context);
    final credits = app.animate.view.value.plan?.credits ?? 0;
    if (!await confirmCost(context, app, l.animateTitle, credits)) return;
    final outcome = await app.animate.submit();
    if (!mounted) return;
    if (outcome == SubmitOutcome.motionOnly) nav.go(AppRoute.render);
    if (outcome == SubmitOutcome.needsConfirmation) showAppSnackbar(context, l.animateNeedsConfirm, tone: SnackbarTone.info);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLocalizations.of(context);
    final t = AppTheme.of(context);
    final nav = AppNavScope.of(context);
    return ListenableBuilder(
      listenable: app.animate.view,
      builder: (context, _) {
        final v = app.animate.view.value;
        final plan = v.plan;
        final aspect = app.current.project?.aspect ?? AspectOption.portrait;
        final made = v.clips.values.toList();
        if (plan == null) return ScreenScaffold(title: l.animateTitle, body: const Center(child: AppSpinner()));
        return ScreenScaffold(
          title: l.animateTitle,
          body: ScreenList(children: <Widget>[
            AnimateStrip(shots: v.eligible, selected: v.selected, aspect: aspect, onToggle: app.animate.toggle, thumbnailOf: (s) => app.media.image(s.imagePath)),
            AppSlider(
              max: plan.n,
              value: plan.k,
              recommended: plan.recommended,
              zone: plan.zone,
              semanticLabel: l.animateTitle,
              valueLabel: '${plan.k}',
              onChanged: app.animate.setCount,
            ),
            Text(l.animateTotal(plan.animatedSeconds, l.creditsCount(plan.credits)), style: t.text.callout),
            SizedBox(height: t.space.s8),
            AnimateWarningCard(plan: plan, confirmedHigh: v.confirmedHigh, allChecked: v.allChecked, onConfirm: app.animate.confirmHigh, onAllChanged: app.animate.setAllChecked),
            if (made.isNotEmpty) SectionHeader(l.animateClips),
            for (final clip in made) Padding(padding: EdgeInsetsDirectional.only(bottom: t.space.s16), child: _clip(app, clip)),
            if (v.voiceOver.isNotEmpty) Text(l.animateVoiceOver, style: t.text.footnote),
            if (v.error != null) ErrorState(error: v.error!),
          ]),
          bottomBar: BottomActionBar(
            primary: PrimaryButton(label: plan.k == 0 ? l.actionContinue : l.animateMake(plan.k), loading: v.submitting, onPressed: v.canSubmit ? _submit : null),
            secondary: made.isEmpty ? null : SecondaryButton(label: l.animateRender, onPressed: () => nav.go(AppRoute.render)),
          ),
        );
      },
    );
  }

  Widget _clip(AppProviders app, Clip clip) {
    final path = clip.videoPath;
    if (path == null) return const Center(child: AppSpinner());
    return FutureBuilder<Uri?>(
      future: app.media.uri(path),
      builder: (context, snapshot) {
        final uri = snapshot.data;
        if (uri == null) return const SizedBox.shrink();
        return ClipPreview(
          key: ValueKey<String>('${clip.id}:$path'),
          clip: clip,
          uri: uri,
          credits: clip.seconds * app.flags.creditCost('clip_per_second'),
          onKeep: () => app.animate.keep(clip.shotId),
          onReject: () => app.animate.reject(clip.shotId),
        );
      },
    );
  }
}
