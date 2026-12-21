import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/pressable.dart';

/// Text selection that belongs to the app. The platform toolbars need a Material or Cupertino app above them and
/// would fail under the app's own `WidgetsApp`, so the selection handle and the Cut, Copy, Paste and Select all menu
/// are drawn here, from the same tokens as everything else.
class AppSelectionControls extends TextSelectionControls {
  AppSelectionControls();

  static const double _hit = 40;
  static const double _dot = 22;

  @override
  Size getHandleSize(double textLineHeight) => const Size(_hit, _hit);

  @override
  Offset getHandleAnchor(TextSelectionHandleType type, double textLineHeight) => const Offset(_hit / 2, 0);

  @override
  Widget buildHandle(BuildContext context, TextSelectionHandleType type, double textLineHeight, [VoidCallback? onTap]) {
    final c = AppTheme.of(context).colors;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: onTap,
      child: SizedBox(
        width: _hit,
        height: _hit,
        child: Align(alignment: Alignment.topCenter, child: Container(width: _dot, height: _dot, decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle))),
      ),
    );
  }

  /// The menu is drawn by [appContextMenuBuilder].
  @override
  Widget buildToolbar(
    BuildContext context,
    Rect globalEditableRegion,
    double textLineHeight,
    Offset selectionMidpoint,
    List<TextSelectionPoint> endpoints,
    TextSelectionDelegate delegate,
    ValueListenable<ClipboardStatus>? clipboardStatus,
    Offset? lastSecondaryTapDownPosition,
  ) =>
      const SizedBox.shrink();
}

/// The Cut, Copy, Paste and Select all menu above or below the selection.
Widget appContextMenuBuilder(BuildContext context, EditableTextState state) {
  return _AppContextMenu(anchors: state.contextMenuAnchors, items: state.contextMenuButtonItems);
}

String _label(AppLocalizations l, ContextMenuButtonItem item) {
  if (item.label != null) return item.label!;
  switch (item.type) {
    case ContextMenuButtonType.cut:
      return l.textCut;
    case ContextMenuButtonType.copy:
      return l.textCopy;
    case ContextMenuButtonType.paste:
      return l.textPaste;
    case ContextMenuButtonType.selectAll:
      return l.textSelectAll;
    case ContextMenuButtonType.delete:
      return l.actionDelete;
    case ContextMenuButtonType.share:
      return l.actionShare;
    case ContextMenuButtonType.searchWeb:
    case ContextMenuButtonType.lookUp:
    case ContextMenuButtonType.liveTextInput:
    case ContextMenuButtonType.custom:
      return item.type.name;
  }
}

class _AppContextMenu extends StatelessWidget {
  const _AppContextMenu({required this.anchors, required this.items});

  final TextSelectionToolbarAnchors anchors;
  final List<ContextMenuButtonItem> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    return TextFieldTapRegion(
      child: CustomSingleChildLayout(
        delegate: _MenuLayout(above: anchors.primaryAnchor, below: anchors.secondaryAnchor ?? anchors.primaryAnchor, gap: t.space.s8, margin: MediaQuery.paddingOf(context)),
        child: Container(
          decoration: BoxDecoration(color: t.colors.bgSecondary, borderRadius: BorderRadius.circular(t.radii.chip), border: Border.all(color: t.colors.borderSubtle, width: hairline(context))),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (final item in items)
                  Pressable(
                    label: _label(l, item),
                    onTap: item.onPressed,
                    style: PressStyle.tint,
                    focusRadius: t.radii.chip,
                    builder: (context, pressed) => Container(
                      alignment: Alignment.center,
                      padding: EdgeInsetsDirectional.symmetric(horizontal: t.space.s16),
                      decoration: BoxDecoration(color: pressed ? t.colors.bgTertiary : null, borderRadius: BorderRadius.circular(t.radii.chip)),
                      child: Text(_label(l, item), style: t.text.callout.copyWith(color: t.colors.textPrimary, fontWeight: FontWeight.w600)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuLayout extends SingleChildLayoutDelegate {
  _MenuLayout({required this.above, required this.below, required this.gap, required this.margin});

  final Offset above;
  final Offset below;
  final double gap;
  final EdgeInsets margin;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => BoxConstraints(maxWidth: constraints.maxWidth - gap * 2);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    var x = above.dx - childSize.width / 2;
    x = x.clamp(gap, size.width - childSize.width - gap).toDouble();
    var y = above.dy - childSize.height - gap;
    if (y < margin.top + gap) y = below.dy + gap;
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_MenuLayout old) => old.above != above || old.below != below || old.gap != gap || old.margin != margin;
}
