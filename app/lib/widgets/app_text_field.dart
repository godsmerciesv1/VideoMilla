import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/widgets/text_selection.dart';

/// A text field built on `EditableText` (blueprint F177): a soft filled box, a rounded corner, an accent border
/// while focused, a hint, an optional error line and an optional live footer (the script editor's word count).
/// Right-to-left aware.
class AppTextField extends StatefulWidget {
  const AppTextField({
    super.key,
    required this.controller,
    this.focusNode,
    this.hint,
    this.semanticLabel,
    this.minLines = 1,
    this.maxLines = 1,
    this.keyboardType,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.enabled = true,
    this.autofocus = false,
    this.errorText,
    this.footerBuilder,
    this.inputFormatters,
    this.maxLength,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String? hint;
  final String? semanticLabel;
  final int minLines;

  /// Null lets the field grow with its text.
  final int? maxLines;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool enabled;
  final bool autofocus;
  final String? errorText;

  /// Rebuilt on every change of the text: the live word count under the script.
  final Widget Function(BuildContext context, String text)? footerBuilder;
  final List<TextInputFormatter>? inputFormatters;
  final int? maxLength;

  @override
  State<AppTextField> createState() => _AppTextFieldState();
}

class _AppTextFieldState extends State<AppTextField> {
  static final AppSelectionControls _controls = AppSelectionControls();
  static const double _selectionAlpha = 0.3;
  static const double _disabledOpacity = 0.5;

  FocusNode? _own;
  FocusNode get _focus => widget.focusNode ?? (_own ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  @override
  void didUpdateWidget(AppTextField old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      (old.focusNode ?? _own)?.removeListener(_onFocus);
      _focus.addListener(_onFocus);
    }
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    final focused = _focus.hasFocus && widget.enabled;
    final hasError = widget.errorText != null;
    final borderColor = hasError ? t.colors.error : (focused ? t.colors.borderFocus : t.colors.borderSubtle);
    final borderWidth = (hasError || focused) ? 2.0 : hairline(context);
    final formatters = <TextInputFormatter>[
      ...?widget.inputFormatters,
      if (widget.maxLength != null) LengthLimitingTextInputFormatter(widget.maxLength),
    ];
    final multiline = widget.maxLines != 1;
    return Semantics(
      textField: true,
      label: widget.semanticLabel ?? widget.hint,
      enabled: widget.enabled,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Opacity(
            opacity: widget.enabled ? 1 : _disabledOpacity,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.enabled ? _focus.requestFocus : null,
              child: AnimatedContainer(
                duration: motionDuration(context, const Duration(milliseconds: 150)),
                constraints: BoxConstraints(minHeight: t.space.control),
                padding: EdgeInsetsDirectional.symmetric(horizontal: t.space.s16, vertical: multiline ? t.space.s16 - t.space.s2 : t.space.s8 + t.space.s4),
                alignment: AlignmentDirectional.centerStart,
                decoration: BoxDecoration(
                  color: t.colors.bgTertiary,
                  borderRadius: BorderRadius.circular(t.radii.input),
                  border: Border.all(color: borderColor, width: borderWidth),
                ),
                child: Stack(
                  alignment: AlignmentDirectional.topStart,
                  children: <Widget>[
                    if (widget.hint != null)
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: widget.controller,
                        builder: (context, v, _) => v.text.isEmpty ? IgnorePointer(child: Text(widget.hint!, style: t.text.body.copyWith(color: t.colors.textTertiary))) : const SizedBox.shrink(),
                      ),
                    EditableText(
                      controller: widget.controller,
                      focusNode: _focus,
                      style: t.text.body,
                      cursorColor: t.colors.accent,
                      backgroundCursorColor: t.colors.textTertiary,
                      selectionColor: t.colors.accent.withValues(alpha: _selectionAlpha),
                      selectionControls: _controls,
                      contextMenuBuilder: appContextMenuBuilder,
                      minLines: widget.minLines,
                      maxLines: widget.maxLines,
                      keyboardType: widget.keyboardType ?? (multiline ? TextInputType.multiline : TextInputType.text),
                      textInputAction: widget.textInputAction,
                      textAlign: TextAlign.start,
                      readOnly: !widget.enabled,
                      autofocus: widget.autofocus,
                      inputFormatters: formatters,
                      onChanged: widget.onChanged,
                      onSubmitted: widget.onSubmitted,
                      onTapOutside: (_) => _focus.unfocus(),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (hasError) Padding(padding: EdgeInsetsDirectional.only(top: t.space.s4, start: t.space.s8), child: Text(widget.errorText!, style: t.text.footnote.copyWith(color: t.colors.error))),
          if (widget.footerBuilder != null)
            Padding(
              padding: EdgeInsetsDirectional.only(top: t.space.s4, start: t.space.s8, end: t.space.s8),
              child: ValueListenableBuilder<TextEditingValue>(valueListenable: widget.controller, builder: (context, v, _) => widget.footerBuilder!(context, v.text)),
            ),
        ],
      ),
    );
  }
}
