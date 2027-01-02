import 'package:flutter/widgets.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icon_sizes.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_icon.dart';
import 'package:videomilla/widgets/app_row.dart';
import 'package:videomilla/widgets/loading_indicator.dart';
import 'package:videomilla/widgets/primary_button.dart';

/// One of the four portraits of a character sheet.
@immutable
class PortraitSlot {
  const PortraitSlot({this.image, this.busy = false, this.failed = false});

  final ImageProvider? image;

  /// The portrait is being made.
  final bool busy;
  final bool failed;
}

/// The four portraits in a two by two grid with a redo button on each, the voice row and the approve button
/// (blueprint F187). A character is approved once, and an approved character is reused for free.
class CharacterSheetGrid extends StatelessWidget {
  const CharacterSheetGrid({
    super.key,
    required this.profile,
    required this.portraits,
    this.onRegenerate,
    this.onApprove,
    this.onPickVoice,
    this.voiceName,
  }) : assert(portraits.length == 4, 'a sheet has four portraits');

  final CharacterProfile profile;
  final List<PortraitSlot> portraits;

  /// Called with the portrait's position, 0 to 3.
  final ValueChanged<int>? onRegenerate;
  final VoidCallback? onApprove;
  final VoidCallback? onPickVoice;

  /// The chosen voice, or null when none is chosen yet.
  final String? voiceName;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    final ready = portraits.every((p) => p.image != null && !p.busy);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (var row = 0; row < 2; row++) ...<Widget>[
          if (row > 0) SizedBox(height: t.space.s8),
          Row(
            children: <Widget>[
              for (var col = 0; col < 2; col++) ...<Widget>[
                if (col > 0) SizedBox(width: t.space.s8),
                Expanded(child: _Portrait(index: row * 2 + col, slot: portraits[row * 2 + col], onRegenerate: profile.approved ? null : onRegenerate)),
              ],
            ],
          ),
        ],
        // An empty tile alone says nothing: why approval is not possible, and what to do about it.
        if (!profile.approved && portraits.any((p) => p.failed && !p.busy)) ...<Widget>[
          SizedBox(height: t.space.s8),
          Semantics(liveRegion: true, child: Text(l.portraitFailed, style: t.text.footnote.copyWith(color: t.colors.error))),
        ],
        SizedBox(height: t.space.s16),
        AppRow(label: l.charVoice, value: voiceName ?? l.charVoiceChoose, onTap: onPickVoice),
        SizedBox(height: t.space.s8),
        profile.approved
            ? Semantics(
                container: true,
                label: l.charApproved,
                child: ExcludeSemantics(
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: <Widget>[AppIcon(AppIconAlias.approve, size: AppIconSizes.nav, color: t.colors.success), SizedBox(width: t.space.s8), Text(l.charApproved, style: t.text.title2.copyWith(color: t.colors.success))]),
                ),
              )
            : PrimaryButton(label: l.charApprove, icon: AppIconAlias.approve, onPressed: ready ? onApprove : null),
      ],
    );
  }
}

class _Portrait extends StatelessWidget {
  const _Portrait({required this.index, required this.slot, required this.onRegenerate});

  final int index;
  final PortraitSlot slot;
  final ValueChanged<int>? onRegenerate;

  static const int decodeWidth = 360;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    final image = slot.image;
    return Semantics(
      container: true,
      label: l.portraitLabel(index + 1),
      child: AspectRatio(
        aspectRatio: 1,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(t.radii.tile),
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              ColoredBox(color: t.colors.bgTertiary),
              if (image != null)
                Image(image: ResizeImage.resizeIfNeeded(decodeWidth, null, image), fit: BoxFit.cover, gaplessPlayback: true, excludeFromSemantics: true)
              else
                Center(child: AppIcon(slot.failed ? AppIconAlias.alert : AppIconAlias.create, size: AppIconSizes.hero, color: slot.failed ? t.colors.error : t.colors.textTertiary)),
              if (slot.busy) ColoredBox(color: t.colors.scrim, child: const Center(child: AppSpinner())),
              if (onRegenerate != null && !slot.busy)
                PositionedDirectional(
                  bottom: t.space.s4,
                  end: t.space.s4,
                  child: _RedoButton(label: l.portraitRedo(index + 1), onTap: () => onRegenerate!(index)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RedoButton extends StatelessWidget {
  const _RedoButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Semantics(
      container: true,
      button: true,
      label: label,
      onTap: onTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: t.space.minTarget,
            height: t.space.minTarget,
            child: Center(
              child: Container(
                width: AppIconSizes.container,
                height: AppIconSizes.container,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: t.colors.bgSecondary, shape: BoxShape.circle),
                child: AppIcon(AppIconAlias.regenerate, size: AppIconSizes.rowLeading, color: t.colors.accent),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
