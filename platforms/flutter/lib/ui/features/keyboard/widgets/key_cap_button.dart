import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/zhuo_theme.dart';

/// Tactile soft-keyboard keycap supporting popup preview, semantics ID, and hold-repeat.
class KeyCapButton extends StatefulWidget {
  const KeyCapButton({
    super.key,
    required this.label,
    required this.palette,
    required this.height,
    required this.onTap,
    this.semanticsId,
    this.semanticsLabel,
    this.subLabel,
    this.icon,
    this.isAction = false,
    this.isAccent = false,
    this.fontSize = 19,
    this.subLabelFontSize = 10,
    this.enablePopup = false,
    this.repeatOnHold = false,
    this.onLongPress,
  });

  final String label;
  final String? subLabel;
  final IconData? icon;
  final String? semanticsId;
  final String? semanticsLabel;
  final KeyboardPalette palette;
  final double height;
  final bool isAction;
  final bool isAccent;
  final double fontSize;
  final double subLabelFontSize;
  final bool enablePopup;
  final bool repeatOnHold;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<KeyCapButton> createState() => _KeyCapButtonState();
}

class _KeyCapButtonState extends State<KeyCapButton> {
  bool _pressed = false;
  Timer? _repeatDelayTimer;
  Timer? _repeatTickTimer;

  void _setPressed(bool next) {
    if (_pressed == next || !mounted) return;
    setState(() => _pressed = next);
  }

  void _cancelRepeat() {
    _repeatDelayTimer?.cancel();
    _repeatDelayTimer = null;
    _repeatTickTimer?.cancel();
    _repeatTickTimer = null;
  }

  @override
  void dispose() {
    _cancelRepeat();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bg = widget.isAccent
        ? widget.palette.accent
        : (widget.isAction
              ? widget.palette.actionKeyBackground
              : widget.palette.keyBackground);
    final fg = widget.isAccent
        ? widget.palette.accentText
        : widget.palette.textPrimary;

    final effectiveBg = _pressed
        ? Color.alphaBlend(widget.palette.accent.withOpacity(0.16), bg)
        : bg;

    final child = AnimatedScale(
      scale: _pressed ? 0.96 : 1.0,
      duration: const Duration(milliseconds: 55),
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Container(
            height: widget.height,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              color: effectiveBg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: widget.palette.border, width: 0.7),
              boxShadow: [
                BoxShadow(
                  color: widget.palette.shadow,
                  offset: const Offset(0, 1.2),
                  blurRadius: 0.8,
                ),
              ],
            ),
            child: widget.icon != null
                ? Icon(widget.icon, size: widget.fontSize + 1, color: fg)
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            widget.label,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: widget.fontSize,
                              fontWeight: widget.isAction
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: fg,
                              height: 1.05,
                            ),
                          ),
                        ),
                      ),
                      if (widget.subLabel != null &&
                          widget.subLabel!.isNotEmpty)
                        Text(
                          widget.subLabel!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: widget.subLabelFontSize,
                            color: widget.isAccent
                                ? widget.palette.accentText.withOpacity(0.85)
                                : widget.palette.textSecondary,
                            height: 1.05,
                          ),
                        ),
                    ],
                  ),
          ),
          if (_pressed && widget.enablePopup && widget.icon == null)
            Positioned(
              top: -(widget.height * 0.92),
              child: IgnorePointer(
                child: Container(
                  constraints: const BoxConstraints(minWidth: 42),
                  height: widget.height * 0.95,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: widget.palette.popupBackground,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: widget.palette.border),
                    boxShadow: [
                      BoxShadow(
                        color: widget.palette.shadow,
                        blurRadius: 8,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Text(
                    widget.label,
                    style: TextStyle(
                      fontSize: widget.fontSize + 6,
                      fontWeight: FontWeight.w600,
                      color: widget.palette.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    final interactive = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) {
        _setPressed(true);
        if (widget.repeatOnHold) {
          _cancelRepeat();
          _repeatDelayTimer = Timer(const Duration(milliseconds: 360), () {
            _repeatTickTimer = Timer.periodic(
              const Duration(milliseconds: 70),
              (_) => widget.onTap(),
            );
          });
        }
      },
      onTapUp: (_) {
        _cancelRepeat();
        _setPressed(false);
      },
      onTapCancel: () {
        _cancelRepeat();
        _setPressed(false);
      },
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: child,
    );

    return Semantics(
      button: true,
      identifier: widget.semanticsId,
      label: widget.semanticsLabel ?? widget.label,
      onTap: widget.onTap,
      child: interactive,
    );
  }
}
