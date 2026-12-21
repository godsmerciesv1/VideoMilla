import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';

/// A small upper-case letter-spaced header above a group (blueprint F172), in the tertiary colour.
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key});

  final String text;

  static const double _tracking = 0.8;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Padding(
      padding: EdgeInsetsDirectional.only(start: t.space.s16, end: t.space.s16, top: t.space.s24, bottom: t.space.s8),
      child: Semantics(header: true, child: Text(text.toUpperCase(), style: t.text.footnote.copyWith(fontWeight: FontWeight.w700, letterSpacing: _tracking))),
    );
  }
}
