import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';

/// The six boxes for the sign-in code (blueprint F308). One hidden field takes the typing, so paste, the
/// number keypad, one-time-code autofill and backspace all work; the boxes just show it. Only digits are kept and
/// the digits always run left to right, also in right-to-left layouts.
class CodeField extends StatefulWidget {
  const CodeField({super.key, this.length = 6, this.controller, this.onChanged, this.onCompleted, this.enabled = true, this.hasError = false, this.autofocus = true, this.semanticLabel});

  final int length;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;

  /// Called once each time the last digit is filled.
  final ValueChanged<String>? onCompleted;
  final bool enabled;

  /// Draws the boxes with the error border.
  final bool hasError;
  final bool autofocus;
  final String? semanticLabel;

  @override
  State<CodeField> createState() => _CodeFieldState();
}

class _CodeFieldState extends State<CodeField> {
  TextEditingController? _ownController;
  final FocusNode _focus = FocusNode();
  String _completedFor = '';

  TextEditingController get _c => widget.controller ?? (_ownController ??= TextEditingController());

  @override
  void initState() {
    super.initState();
    _c.addListener(_rebuild);
    _focus.addListener(_rebuild);
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  void _changed(String v) {
    widget.onChanged?.call(v);
    if (v.length == widget.length) {
      if (_completedFor != v) {
        _completedFor = v;
        widget.onCompleted?.call(v);
      }
    } else {
      _completedFor = '';
    }
  }

  @override
  void dispose() {
    _c.removeListener(_rebuild);
    _focus.dispose();
    _ownController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final text = _c.text;
    final activeIndex = text.length < widget.length ? text.length : widget.length - 1;
    final digitStyle = t.text.mono.copyWith(letterSpacing: 0);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Semantics(
        textField: true,
        label: widget.semanticLabel ?? AppLocalizations.of(context).codeFieldLabel,
        value: text,
        enabled: widget.enabled,
        child: ExcludeSemantics(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.enabled ? _focus.requestFocus : null,
            child: SizedBox(
              height: t.space.control + t.space.s8,
              child: Stack(
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      for (var i = 0; i < widget.length; i++) ...<Widget>[
                        if (i > 0) SizedBox(width: t.space.s8),
                        Expanded(
                          child: Container(
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: t.colors.bgTertiary,
                              borderRadius: BorderRadius.circular(t.radii.input),
                              border: Border.all(
                                color: widget.hasError ? t.colors.error : (_focus.hasFocus && i == activeIndex ? t.colors.borderFocus : t.colors.borderSubtle),
                                width: (widget.hasError || (_focus.hasFocus && i == activeIndex)) ? 2 : hairline(context),
                              ),
                            ),
                            child: Text(i < text.length ? text[i] : '', style: digitStyle),
                          ),
                        ),
                      ],
                    ],
                  ),
                  Positioned.fill(
                    child: Opacity(
                      opacity: 0,
                      child: EditableText(
                        controller: _c,
                        focusNode: _focus,
                        style: digitStyle,
                        cursorColor: t.colors.accent,
                        backgroundCursorColor: t.colors.textTertiary,
                        keyboardType: TextInputType.number,
                        autofillHints: const <String>[AutofillHints.oneTimeCode],
                        readOnly: !widget.enabled,
                        autofocus: widget.autofocus,
                        maxLines: 1,
                        inputFormatters: <TextInputFormatter>[FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(widget.length)],
                        onChanged: _changed,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
