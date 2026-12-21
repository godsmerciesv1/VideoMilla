import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icon_sizes.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/widgets/app_icon.dart';

/// Centres [child] when there is room, and lets it scroll when there is not (large text on a small screen), so
/// nothing ever overflows.
class CenteredScroll extends StatelessWidget {
  const CenteredScroll({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) => SingleChildScrollView(
        child: ConstrainedBox(constraints: BoxConstraints(minHeight: c.hasBoundedHeight ? c.maxHeight : 0), child: Center(child: child)),
      ),
    );
  }
}

/// An icon, a title and an optional subtitle, centred (blueprint F173).
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.subtitle, this.action});

  final AppIconAlias icon;
  final String title;
  final String? subtitle;

  /// An optional button under the text.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return CenteredScroll(
      child: Padding(
        padding: EdgeInsetsDirectional.all(t.space.s32),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: t.space.sheetMaxWidth),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              AppIconTile(icon, box: t.space.s64 + t.space.s8, iconSize: AppIconSizes.hero),
              SizedBox(height: t.space.s16),
              Text(title, textAlign: TextAlign.center, style: t.text.title1),
              if (subtitle != null) ...<Widget>[SizedBox(height: t.space.s8), Text(subtitle!, textAlign: TextAlign.center, style: t.text.callout)],
              if (action != null) ...<Widget>[SizedBox(height: t.space.s24), action!],
            ],
          ),
        ),
      ),
    );
  }
}
