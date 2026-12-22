import 'package:flutter/widgets.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icon_sizes.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_chip.dart';
import 'package:videomilla/widgets/app_icon.dart';
import 'package:videomilla/widgets/loading_indicator.dart';
import 'package:videomilla/widgets/pressable.dart';
import 'package:videomilla/widgets/status_chip.dart';

/// One shot on the board (blueprint F186): its picture at the video's shape, the shot number, the status, whether it
/// is Animated or Pan / zoom, and what it costs. The board rebuilds it from the provider's notifier. Pictures are
/// decoded at 360 px so a board of 15 stays light on a small phone.
class ShotCard extends StatelessWidget {
  const ShotCard({super.key, required this.shot, required this.aspect, this.thumbnail, this.credits, this.onTap});

  final Shot shot;
  final AspectOption aspect;

  /// The shot's picture. Null shows a placeholder.
  final ImageProvider? thumbnail;

  /// What the next action on this shot costs, shown as a badge. Null hides it.
  final int? credits;
  final VoidCallback? onTap;

  static const int thumbnailWidth = 360;

  bool get _working => shot.state == ShotState.generating || shot.state == ShotState.reserved;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    final animated = shot.motion == MotionKind.animate;
    final motionLabel = animated ? l.shotAnimated : l.shotPanZoom;
    final spoken = '${l.shotLabel(shot.order + 1)}, ${StatusChip.shotLabel(l, shot.state)}, $motionLabel${credits == null ? '' : ', $credits'}';
    final ratio = aspect == AspectOption.landscape ? 16 / 9 : 9 / 16;
    final image = thumbnail;
    return Pressable(
      label: spoken,
      onTap: onTap,
      focusRadius: t.radii.shot,
      constrain: false,
      builder: (context, _) => Container(
        decoration: BoxDecoration(color: t.colors.bgSecondary, borderRadius: BorderRadius.circular(t.radii.shot), border: Border.all(color: t.colors.borderSubtle, width: hairline(context))),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            AspectRatio(
              aspectRatio: ratio,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  ColoredBox(color: t.colors.bgTertiary),
                  if (image != null)
                    Image(
                      image: ResizeImage.resizeIfNeeded(thumbnailWidth, null, image),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      excludeFromSemantics: true,
                      errorBuilder: (context, error, stack) => Center(child: AppIcon(AppIconAlias.alert, size: AppIconSizes.hero, color: t.colors.textTertiary)),
                    )
                  else
                    Center(child: AppIcon(AppIconAlias.create, size: AppIconSizes.hero, color: t.colors.textTertiary)),
                  if (_working) ColoredBox(color: t.colors.scrim, child: const Center(child: AppSpinner())),
                  PositionedDirectional(top: t.space.s8, start: t.space.s8, child: AppChip(label: '${shot.order + 1}', tone: ChipTone.neutral)),
                  if (credits != null) PositionedDirectional(top: t.space.s8, end: t.space.s8, child: AppChip(label: '$credits', icon: AppIconAlias.credits, tone: ChipTone.accent)),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsetsDirectional.all(t.space.s8),
              child: Wrap(
                spacing: t.space.s4,
                runSpacing: t.space.s4,
                children: <Widget>[
                  StatusChip.shot(shot.state),
                  AppChip(label: motionLabel, icon: animated ? AppIconAlias.animate : AppIconAlias.pan, tone: animated ? ChipTone.accent : ChipTone.neutral),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
