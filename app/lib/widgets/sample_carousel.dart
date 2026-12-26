import 'package:flutter/widgets.dart';
import 'package:videomilla/core/providers/samples_provider.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_sheet.dart';
import 'package:videomilla/widgets/pressable.dart';
import 'package:videomilla/widgets/preview_player.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/section_header.dart';
import 'package:videomilla/widgets/video_preview.dart';

/// Sample videos on Home (blueprint F195). Takes no room at all while there are no samples. "Make one like this"
/// fills the script screen; nothing is spent.
class SampleCarousel extends StatelessWidget {
  const SampleCarousel({super.key, required this.provider, required this.onRemake, this.posterOf, this.createPlayer});

  final SamplesProvider provider;

  /// Called after a project has been filled from the sample.
  final VoidCallback onRemake;
  final ImageProvider Function(Uri url)? posterOf;
  final PreviewPlayer Function(Uri uri)? createPlayer;

  static const double _width = 144;

  Future<void> _open(BuildContext context, Sample sample) => showAppSheet<void>(
        context,
        semanticLabel: sample.title,
        builder: (sheet) {
          final l = AppLocalizations.of(sheet);
          final t = AppTheme.of(sheet);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              VideoPreview(uri: provider.resolve(sample.src), createPlayer: createPlayer, autoplay: true),
              SizedBox(height: t.space.s8),
              Text(l.sampleLabel, style: t.text.footnote),
              if (sample.canRemake) ...<Widget>[
                SizedBox(height: t.space.s16),
                PrimaryButton(
                  label: l.sampleRemake,
                  onPressed: () async {
                    final project = await provider.makeOneLike(sample);
                    if (project == null || !sheet.mounted) return;
                    Navigator.of(sheet).pop();
                    onRemake();
                  },
                ),
              ],
            ],
          );
        },
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: provider.view,
        builder: (context, _) {
          final samples = provider.view.value.samples;
          if (samples.isEmpty) return const SizedBox.shrink();
          final t = AppTheme.of(context);
          final l = AppLocalizations.of(context);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SectionHeader(l.samplesTitle),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    for (final s in samples)
                      Padding(
                        padding: EdgeInsetsDirectional.only(end: t.space.s8),
                        child: SizedBox(
                          width: _width,
                          child: Pressable(
                            label: '${s.title}, ${l.sampleLabel}',
                            onTap: () => _open(context, s),
                            builder: (context, pressed) => Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(t.radii.card),
                                  child: AspectRatio(
                                    aspectRatio: 9 / 16,
                                    child: ColoredBox(
                                      color: t.colors.bgTertiary,
                                      child: Image(
                                        image: posterOf?.call(provider.resolve(s.poster)) ?? NetworkImage(provider.resolve(s.poster).toString()),
                                        fit: BoxFit.cover,
                                        errorBuilder: (context, error, stack) => const SizedBox.shrink(),
                                      ),
                                    ),
                                  ),
                                ),
                                SizedBox(height: t.space.s4),
                                Text(s.title, style: t.text.title2, maxLines: 1, overflow: TextOverflow.ellipsis),
                                Text(l.sampleLabel, style: t.text.caption),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      );
}
