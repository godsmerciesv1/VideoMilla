import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/core/models/series.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/widgets/app_card.dart';

/// A series on Home (blueprint F198): title, how many episodes, and the latest summary.
class SeriesCard extends StatelessWidget {
  const SeriesCard({super.key, required this.series, this.onTap});

  final Series series;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final summary = series.summary.trim();
    final count = l.seriesEpisodes(series.episodeIds.length);
    return AppCard(
      label: series.title,
      value: summary.isEmpty ? count : '$count · $summary',
      leading: AppIconAlias.play,
      chevron: true,
      onTap: onTap,
    );
  }
}
