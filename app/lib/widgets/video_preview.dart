import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/colors.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/utils/formatters.dart';
import 'package:videomilla/widgets/app_icon.dart';
import 'package:videomilla/widgets/loading_indicator.dart';
import 'package:videomilla/widgets/pressable.dart';
import 'package:videomilla/widgets/preview_player.dart';

/// Plays a video with play and pause, a scrub bar and the time (blueprint F189). An optional [caption] is shown over
/// the picture the way the burned-in captions will look. [uri] is a `file:` address on Android and a `blob:` address
/// on the web; the screen resolves the stored media to it. Pass [createPlayer] to use another player (tests do).
class VideoPreview extends StatefulWidget {
  const VideoPreview({super.key, required this.uri, this.caption, this.createPlayer, this.autoplay = false});

  final Uri uri;
  final String? caption;
  final PreviewPlayer Function(Uri uri)? createPlayer;
  final bool autoplay;

  @override
  State<VideoPreview> createState() => _VideoPreviewState();
}

class _VideoPreviewState extends State<VideoPreview> {
  late PreviewPlayer _player;
  static const Duration _skip = Duration(seconds: 5);

  @override
  void initState() {
    super.initState();
    _open();
  }

  void _open() {
    _player = (widget.createPlayer ?? VideoPlayerPreviewPlayer.new)(widget.uri);
    _player.initialize().then((_) {
      if (mounted && widget.autoplay) _player.play();
    });
  }

  @override
  void didUpdateWidget(VideoPreview old) {
    super.didUpdateWidget(old);
    if (old.uri != widget.uri) {
      _player.dispose();
      _open();
    }
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    return ValueListenableBuilder<PreviewState>(
      valueListenable: _player.state,
      builder: (context, s, _) {
        if (s.failed) {
          return Container(
            padding: EdgeInsetsDirectional.all(t.space.s24),
            decoration: BoxDecoration(color: t.colors.bgSecondary, borderRadius: BorderRadius.circular(t.radii.card)),
            child: Row(children: <Widget>[AppIcon(AppIconAlias.alert, color: t.colors.error), SizedBox(width: t.space.s16), Expanded(child: Text(l.previewError, style: t.text.callout))]),
          );
        }
        final total = s.duration.inMilliseconds;
        final fraction = total <= 0 ? 0.0 : (s.position.inMilliseconds / total).clamp(0.0, 1.0).toDouble();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ClipRRect(
              borderRadius: BorderRadius.circular(t.radii.card),
              child: AspectRatio(
                aspectRatio: s.aspectRatio,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    ColoredBox(color: t.colors.bgTertiary),
                    if (s.initialized) _player.buildView(context) else const Center(child: AppSpinner()),
                    if (widget.caption != null && widget.caption!.isNotEmpty)
                      PositionedDirectional(
                        start: t.space.s16,
                        end: t.space.s16,
                        bottom: t.space.s24,
                        child: Center(
                          child: Container(
                            padding: EdgeInsetsDirectional.symmetric(horizontal: t.space.s16, vertical: t.space.s8),
                            decoration: BoxDecoration(color: t.colors.scrim, borderRadius: BorderRadius.circular(t.radii.tile)),
                            // Burned-in captions are white whatever the theme, so this reads the light palette's white.
                            child: Text(widget.caption!, textAlign: TextAlign.center, style: t.text.title2.copyWith(color: AppColors.light.accentInk)),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SizedBox(height: t.space.s8),
            Row(
              children: <Widget>[
                Pressable(
                  label: s.playing ? l.previewPause : l.previewPlay,
                  onTap: s.initialized ? () => s.playing ? _player.pause() : _player.play() : null,
                  focusRadius: t.radii.chip,
                  builder: (context, _) => Center(child: AppIcon(s.playing ? AppIconAlias.pause : AppIconAlias.play, size: t.space.s24, color: t.colors.accent)),
                ),
                SizedBox(width: t.space.s8),
                Text(formatDuration(s.position), style: t.text.footnote),
                SizedBox(width: t.space.s8),
                Expanded(child: _Scrubber(fraction: fraction, label: l.previewPosition, valueText: formatDuration(s.position), increasedText: formatDuration(_clamp(s.position + _skip, s.duration)), decreasedText: formatDuration(_clamp(s.position - _skip, s.duration)), enabled: s.initialized, onSeek: (f) => _player.seekTo(Duration(milliseconds: (f * total).round())), onSkip: (d) => _player.seekTo(_clamp(s.position + d, s.duration)))),
                SizedBox(width: t.space.s8),
                Text(formatDuration(s.duration), style: t.text.footnote),
              ],
            ),
          ],
        );
      },
    );
  }

  static Duration _clamp(Duration d, Duration max) => d < Duration.zero ? Duration.zero : (d > max ? max : d);

  /// Exposed for the skip size, so tests and screens agree on it.
  static Duration get skip => _skip;
}

class _Scrubber extends StatelessWidget {
  const _Scrubber({required this.fraction, required this.label, required this.valueText, required this.increasedText, required this.decreasedText, required this.enabled, required this.onSeek, required this.onSkip});

  final double fraction;
  final String label;
  final String valueText;
  final String increasedText;
  final String decreasedText;
  final bool enabled;
  final ValueChanged<double> onSeek;
  final ValueChanged<Duration> onSkip;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Semantics(
      slider: true,
      label: label,
      value: valueText,
      increasedValue: increasedText,
      decreasedValue: decreasedText,
      onIncrease: enabled ? () => onSkip(_VideoPreviewState.skip) : null,
      onDecrease: enabled ? () => onSkip(-_VideoPreviewState.skip) : null,
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, c) {
            void seekAt(double dx) {
              if (!enabled || c.maxWidth <= 0) return;
              var f = (dx / c.maxWidth).clamp(0.0, 1.0).toDouble();
              if (rtl) f = 1 - f;
              onSeek(f);
            }

            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => seekAt(d.localPosition.dx),
              onHorizontalDragUpdate: (d) => seekAt(d.localPosition.dx),
              child: SizedBox(height: t.space.minTarget, child: Center(child: AppProgressBar(value: fraction, semanticLabel: label))),
            );
          },
        ),
      ),
    );
  }
}
