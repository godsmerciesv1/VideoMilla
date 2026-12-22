import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/icon_sizes.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_icon.dart';
import 'package:videomilla/widgets/pressable.dart';

enum SnackbarTone { success, error, info }

OverlayEntry? _current;
Timer? _timer;

/// Closes the message that is showing, if any.
void dismissAppSnackbar() {
  _timer?.cancel();
  _timer = null;
  _current?.remove();
  _current = null;
}

/// A short message that floats above the bottom bar (blueprint F182): every save, delete, export and share says
/// whether it worked. One at a time: a new one replaces the old. A tap closes it, and it closes itself after
/// [duration]. [bottomOffset] lifts it above a bottom action bar. Screen readers hear it as a live message.
void showAppSnackbar(
  BuildContext context,
  String message, {
  SnackbarTone tone = SnackbarTone.info,
  String? actionLabel,
  VoidCallback? onAction,
  Duration duration = const Duration(seconds: 4),
  double bottomOffset = 0,
}) {
  dismissAppSnackbar();
  final overlay = Overlay.of(context, rootOverlay: true);
  final entry = OverlayEntry(builder: (ctx) => _SnackbarView(message: message, tone: tone, actionLabel: actionLabel, onAction: onAction, bottomOffset: bottomOffset));
  _current = entry;
  overlay.insert(entry);
  _timer = Timer(duration, () {
    if (identical(_current, entry)) dismissAppSnackbar();
  });
}

class _SnackbarView extends StatelessWidget {
  const _SnackbarView({required this.message, required this.tone, required this.actionLabel, required this.onAction, required this.bottomOffset});

  final String message;
  final SnackbarTone tone;
  final String? actionLabel;
  final VoidCallback? onAction;
  final double bottomOffset;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    final mq = MediaQuery.of(context);
    final icon = tone == SnackbarTone.success ? AppIconAlias.check : (tone == SnackbarTone.error ? AppIconAlias.alert : AppIconAlias.info);
    final color = tone == SnackbarTone.success ? t.colors.success : (tone == SnackbarTone.error ? t.colors.error : t.colors.accent);
    return PositionedDirectional(
      start: t.space.s16,
      end: t.space.s16,
      bottom: bottomOffset + t.space.s16 + (mq.viewInsets.bottom > 0 ? mq.viewInsets.bottom : mq.padding.bottom),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: t.space.sheetMaxWidth),
          child: Semantics(
            liveRegion: true,
            container: true,
            label: message,
            child: Pressable(
              label: l.snackbarDismiss,
              onTap: dismissAppSnackbar,
              focusRadius: t.radii.card,
              constrain: false,
              builder: (context, _) => Container(
                padding: EdgeInsetsDirectional.all(t.space.s16),
                decoration: BoxDecoration(color: t.colors.bgSecondary, borderRadius: BorderRadius.circular(t.radii.card), border: Border.all(color: t.colors.borderSubtle, width: hairline(context))),
                child: Row(
                  children: <Widget>[
                    AppIcon(icon, size: AppIconSizes.nav, color: color),
                    SizedBox(width: t.space.s16),
                    Expanded(child: Text(message, style: t.text.callout.copyWith(color: t.colors.textPrimary))),
                    if (actionLabel != null) ...<Widget>[
                      SizedBox(width: t.space.s8),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          dismissAppSnackbar();
                          onAction?.call();
                        },
                        child: Padding(padding: EdgeInsetsDirectional.all(t.space.s8), child: Text(actionLabel!, style: t.text.callout.copyWith(color: t.colors.accent, fontWeight: FontWeight.w700))),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
