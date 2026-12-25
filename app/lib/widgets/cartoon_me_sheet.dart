import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/providers/auth_provider.dart';
import 'package:videomilla/core/providers/character_provider.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';
import 'package:videomilla/core/providers/flags_provider.dart';
import 'package:videomilla/core/providers/reference_provider.dart';
import 'package:videomilla/widgets/app_sheet.dart';
import 'package:videomilla/widgets/auth_sheet.dart';
import 'package:videomilla/widgets/character_sheet_grid.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/loading_indicator.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/sheet_parts.dart';

/// Cartoon Me (blueprint F312, Section 55): consent, one photo, four cartoon portraits to approve. The cast screen
/// shows its button only when `flags.cartoonMeEnabled`. The photo is held only while the portraits are drawn.
class CartoonMeDeps {
  const CartoonMeDeps({
    required this.characters,
    required this.auth,
    required this.flags,
    required this.current,
    required this.pickPhoto,
    required this.prepare,
    required this.confirmCost,
    required this.imageOf,
    required this.language,
  });

  final CharacterProvider characters;
  final AuthProvider auth;
  final FlagsProvider flags;
  final CurrentProjectProvider current;

  /// Takes or picks one photo; null when cancelled.
  final Future<Uint8List?> Function() pickPhoto;

  /// Shrinks the photo to 512 px and drops its metadata.
  final ReferencePreparer prepare;
  final Future<bool> Function(int cost) confirmCost;
  final ImageProvider? Function(String mediaRef) imageOf;
  final String language;
}

Future<void> showCartoonMeSheet(BuildContext context, CartoonMeDeps deps) => showAppSheet<void>(
      context,
      semanticLabel: AppLocalizations.of(context).selfTitle,
      builder: (_) => CartoonMeSheetBody(deps: deps),
    );

class CartoonMeSheetBody extends StatefulWidget {
  const CartoonMeSheetBody({super.key, required this.deps});

  final CartoonMeDeps deps;

  @override
  State<CartoonMeSheetBody> createState() => _CartoonMeSheetBodyState();
}

class _CartoonMeSheetBodyState extends State<CartoonMeSheetBody> {
  String? _characterId;
  int? _done;
  bool _working = false;

  CartoonMeDeps get d => widget.deps;

  @override
  void initState() {
    super.initState();
    for (final c in d.characters.view.value.characters) {
      if (c.templateId == CharacterProvider.selfTemplateId) _characterId = c.id;
    }
  }

  Future<void> _make() async {
    if (_working) return;
    final name = AppLocalizations.of(context).selfName;
    final raw = await d.pickPhoto();
    if (raw == null || !mounted) return;
    final existing = _characterId == null ? null : d.characters.byId(_characterId!);
    final missing = CharacterProvider.portraitCount - (existing?.portraitPaths.where((p) => p.isNotEmpty).length ?? 0);
    if (!await d.confirmCost(missing * d.flags.creditCost('portrait'))) return;
    if (!mounted) return;
    setState(() {
      _working = true;
      _done = CharacterProvider.portraitCount - missing;
    });
    try {
      final made = await d.characters.makeSelfSheet(
        await d.prepare(raw),
        name: name,
        characterId: _characterId,
        onProgress: (n) {
          if (mounted) setState(() => _done = n);
        },
      );
      if (made != null) _characterId = made.id;
    } on Object {
      // the photo could not be read; nothing was made or charged
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  static String? _refusal(AppLocalizations l, AppError? e) => switch (e?.detail) {
        'selfie_no_face' => l.selfNoFace,
        'selfie_many_faces' => l.selfManyFaces,
        'selfie_minor' => l.selfMinor,
        'selfie_explicit' => l.selfExplicit,
        'cartoon_me_limit' => l.selfLimit,
        _ => null,
      };

  @override
  Widget build(BuildContext context) {
    if (!d.flags.cartoonMeEnabled) return const SizedBox.shrink();
    final t = AppTheme.of(context);
    final l = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[d.auth.view, d.characters.view]),
      builder: (context, _) {
        final account = d.auth.view.value.account;
        final style = d.current.project?.styleId;
        final CharacterProfile? me = _characterId == null ? null : d.characters.byId(_characterId!);
        final error = d.characters.view.value.error;
        final refusal = _refusal(l, error);
        final complete = me != null && CharacterProvider.hasSheet(me);
        final List<Widget> body;
        if (!d.auth.signedIn) {
          body = <Widget>[PrimaryButton(label: l.authTitle, onPressed: () => showAuthSheet(context, auth: d.auth, flags: d.flags, language: d.language))];
        } else if (style == null || !style.isCartoon) {
          body = <Widget>[Text(l.selfCartoonOnly, style: t.text.callout)];
        } else if (!account.cartoonMeAttested) {
          body = <Widget>[
            Text(l.selfConsent, style: t.text.title2),
            SizedBox(height: t.space.s8),
            Text(l.selfConsentNote, style: t.text.callout),
            SizedBox(height: t.space.s16),
            PrimaryButton(label: l.selfConfirm, onPressed: () => d.auth.attestAdult()),
          ];
        } else {
          body = <Widget>[
            Text(l.selfConsentNote, style: t.text.callout),
            SizedBox(height: t.space.s16),
            if (_working) ...<Widget>[
              const Center(child: AppSpinner()),
              SizedBox(height: t.space.s8),
              Text(l.selfMaking(((_done ?? 0) + 1).clamp(1, CharacterProvider.portraitCount), CharacterProvider.portraitCount), style: t.text.callout, textAlign: TextAlign.center),
            ] else if (me == null)
              PrimaryButton(label: l.selfPick, onPressed: _make)
            else ...<Widget>[
              CharacterSheetGrid(
                profile: me,
                portraits: <PortraitSlot>[
                  for (var i = 0; i < CharacterProvider.portraitCount; i++)
                    PortraitSlot(
                      image: i < me.portraitPaths.length && me.portraitPaths[i].isNotEmpty ? d.imageOf(me.portraitPaths[i]) : null,
                      busy: d.characters.view.value.sheets[me.id]?.pending.contains(i) ?? false,
                    ),
                ],
                onRegenerate: complete
                    ? (i) async {
                        if (await d.confirmCost(d.flags.creditCost('portrait'))) await d.characters.regeneratePortrait(me.id, i);
                      }
                    : null,
                onApprove: complete
                    ? () async {
                        await d.characters.approve(me.id);
                        if (context.mounted) Navigator.of(context).pop();
                      }
                    : null,
              ),
              if (!complete) ...<Widget>[SizedBox(height: t.space.s8), SecondaryButton(label: l.selfRetry, onPressed: _make)],
            ],
            if (refusal != null)
              Padding(padding: EdgeInsetsDirectional.only(top: t.space.s8), child: Semantics(liveRegion: true, child: Text(refusal, style: t.text.callout.copyWith(color: t.colors.error))))
            else if (error != null)
              ErrorState(error: error),
          ];
        }
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[SheetTitle(l.selfTitle), ...body]);
      },
    );
  }
}
