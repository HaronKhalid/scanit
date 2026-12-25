import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A [Slider] that jumps back to [defaultValue] when double-tapped.
///
/// The slider's own tap/drag handling claims single taps, so double taps are
/// detected with a raw [Listener] (outside the gesture arena) instead of a
/// competing recognizer.
class ResettableSlider extends StatefulWidget {
  const ResettableSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.defaultValue,
    required this.onChanged,
    this.onChangeEnd,
    this.divisions,
    this.semanticLabel,
  });

  final double value;
  final double min;
  final double max;
  final double defaultValue;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;
  final int? divisions;
  final String? semanticLabel;

  @override
  State<ResettableSlider> createState() => _ResettableSliderState();
}

class _ResettableSliderState extends State<ResettableSlider> {
  static const _doubleTapWindow = Duration(milliseconds: 320);
  static const _tapSlop = 18.0;

  DateTime? _lastTapUp;
  Offset? _lastTapPosition;
  Offset? _downPosition;

  void _reset() {
    HapticFeedback.selectionClick();
    widget.onChanged(widget.defaultValue);
    widget.onChangeEnd?.call(widget.defaultValue);
  }

  void _onPointerUp(PointerUpEvent e) {
    final down = _downPosition;
    _downPosition = null;
    // Ignore drags: only short, nearly stationary taps count.
    if (down == null || (e.position - down).distance > _tapSlop) {
      _lastTapUp = null;
      return;
    }
    final now = DateTime.now();
    final last = _lastTapUp;
    final lastPos = _lastTapPosition;
    if (last != null &&
        now.difference(last) <= _doubleTapWindow &&
        lastPos != null &&
        (e.position - lastPos).distance <= _tapSlop * 2) {
      _lastTapUp = null;
      _reset();
      return;
    }
    _lastTapUp = now;
    _lastTapPosition = e.position;
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      hint: 'Double tap to reset',
      onLongPressHint: null,
      child: Listener(
        onPointerDown: (e) => _downPosition = e.position,
        onPointerUp: _onPointerUp,
        onPointerCancel: (_) => _downPosition = null,
        child: Slider(
          value: widget.value.clamp(widget.min, widget.max),
          min: widget.min,
          max: widget.max,
          divisions: widget.divisions,
          label: widget.semanticLabel,
          onChanged: widget.onChanged,
          onChangeEnd: widget.onChangeEnd,
        ),
      ),
    );
  }
}

/// Double-tapping [child] (e.g. a slider's label or value) calls [onReset].
class ResetOnDoubleTap extends StatelessWidget {
  const ResetOnDoubleTap({
    super.key,
    required this.onReset,
    required this.child,
  });

  final VoidCallback onReset;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTap: () {
        HapticFeedback.selectionClick();
        onReset();
      },
      child: child,
    );
  }
}
