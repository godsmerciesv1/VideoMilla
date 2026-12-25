import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/widgets/app_chip.dart';
import 'package:videomilla/widgets/shot_card.dart';

/// A sideways strip of shot cards (blueprint F199). Tapping a card switches it between Animated and Pan / zoom;
/// a shot with a spoken line carries a talking mark.
class AnimateStrip extends StatelessWidget {
  const AnimateStrip({super.key, required this.shots, required this.selected, required this.aspect, required this.onToggle, this.thumbnailOf});

  final List<Shot> shots;
  final List<String> selected;
  final AspectOption aspect;
  final ValueChanged<String> onToggle;
  final ImageProvider? Function(Shot shot)? thumbnailOf;

  static const double _cardWidth = 144;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (final shot in shots)
            Padding(
              padding: EdgeInsetsDirectional.only(end: t.space.s8),
              child: SizedBox(
                width: _cardWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    ShotCard(
                      key: ValueKey<String>('animate-${shot.id}'),
                      shot: shot.copyWith(motion: selected.contains(shot.id) ? MotionKind.animate : (shot.motion == MotionKind.animate ? MotionKind.zoomIn : shot.motion)),
                      aspect: aspect,
                      thumbnail: thumbnailOf?.call(shot),
                      onTap: () => onToggle(shot.id),
                    ),
                    if (shot.lines.isNotEmpty) Padding(padding: EdgeInsetsDirectional.only(top: t.space.s4), child: AppChip(label: l.animateTalking, icon: AppIconAlias.animate)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
