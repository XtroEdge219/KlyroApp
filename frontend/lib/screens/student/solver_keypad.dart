import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/ios_widgets.dart';

/// The four key sets of [ScientificKeypad].
enum KeypadMode { basic, functions, calculus, letters }

enum _Tone { digit, fn, op, word }

/// One key: what it shows, what it types ('|' marks where the cursor lands,
/// so "sin(|)" leaves it inside the brackets) and its spoken name.
class _K {
  final String label;
  final String insert;
  final String say;
  final _Tone tone;
  const _K(this.label, this.insert, this.say, [this.tone = _Tone.fn]);
}

/// Full scientific calculator keypad for the Solver: numbers and operators,
/// functions (trig, logs, roots, n!, nCr), calculus and algebra words, and
/// letters/Greek, in a 6 × 4 grid, plus a pinned row to move the cursor,
/// add a space, clear and delete. Everything it types is readable text the
/// built-in solver or the AI understands.
class ScientificKeypad extends StatefulWidget {
  /// Types [text] at the cursor and leaves the cursor [caret] characters in.
  final void Function(String text, int caret) onInsert;
  final VoidCallback onBackspace;
  final VoidCallback onClear;

  /// Moves the cursor by this many characters (−1 left, 1 right).
  final ValueChanged<int> onMoveCursor;

  /// Folds the keypad away. Without it there is no close key (a sheet that
  /// holds the keypad has its own Done).
  final VoidCallback? onClose;

  const ScientificKeypad({
    super.key,
    required this.onInsert,
    required this.onBackspace,
    required this.onClear,
    required this.onMoveCursor,
    this.onClose,
  });

  static const double keyHeight = 44;
  static const double gap = 6;

  static const Map<KeypadMode, String> modeLabels = {
    KeypadMode.basic: '123',
    KeypadMode.functions: 'f(x)',
    KeypadMode.calculus: 'Calc',
    KeypadMode.letters: 'abc',
  };

  static const Map<KeypadMode, List<_K>> _keys = {
    KeypadMode.basic: [
      _K('7', '7', '7', _Tone.digit),
      _K('8', '8', '8', _Tone.digit),
      _K('9', '9', '9', _Tone.digit),
      _K('÷', '÷', 'divide', _Tone.op),
      _K('(', '(', 'open bracket'),
      _K(')', ')', 'close bracket'),
      _K('4', '4', '4', _Tone.digit),
      _K('5', '5', '5', _Tone.digit),
      _K('6', '6', '6', _Tone.digit),
      _K('×', '×', 'times', _Tone.op),
      _K('x²', '²', 'squared'),
      _K('√', '√(|)', 'square root'),
      _K('1', '1', '1', _Tone.digit),
      _K('2', '2', '2', _Tone.digit),
      _K('3', '3', '3', _Tone.digit),
      _K('−', '−', 'minus', _Tone.op),
      _K('xⁿ', '^', 'to the power'),
      _K('π', 'π', 'pi'),
      _K('0', '0', '0', _Tone.digit),
      _K('.', '.', 'decimal point', _Tone.digit),
      _K('=', ' = ', 'equals', _Tone.op),
      _K('+', '+', 'plus', _Tone.op),
      _K('x', 'x', 'x'),
      _K('%', '%', 'percent'),
    ],
    KeypadMode.functions: [
      _K('sin', 'sin(|)', 'sine'),
      _K('cos', 'cos(|)', 'cosine'),
      _K('tan', 'tan(|)', 'tangent'),
      _K('ln', 'ln(|)', 'natural log'),
      _K('log', 'log(|)', 'log base 10'),
      _K('eˣ', 'e^(|)', 'e to the power'),
      _K('sin⁻¹', 'sin⁻¹(|)', 'inverse sine'),
      _K('cos⁻¹', 'cos⁻¹(|)', 'inverse cosine'),
      _K('tan⁻¹', 'tan⁻¹(|)', 'inverse tangent'),
      _K('∛', '∛(|)', 'cube root'),
      _K('ⁿ√', 'root(|, )', 'nth root'),
      _K('rad', ' rad', 'radians'),
      _K('x³', '³', 'cubed'),
      _K('x⁻¹', '⁻¹', 'reciprocal'),
      _K('10ˣ', '10^(|)', '10 to the power'),
      _K('n!', '!', 'factorial'),
      _K('|x|', 'abs(|)', 'absolute value'),
      _K('e', 'e', 'e'),
      _K('nCr', 'nCr(|, )', 'combinations'),
      _K('nPr', 'nPr(|, )', 'permutations'),
      _K('a/b', '(|)/()', 'fraction'),
      _K('°', '°', 'degrees'),
      _K('(', '(', 'open bracket'),
      _K(')', ')', 'close bracket'),
    ],
    KeypadMode.calculus: [
      _K('d/dx', 'derivative of ', 'derivative'),
      _K('∫', 'integral of ', 'integral'),
      _K('∫ₐᵇ', 'integral of | from  to ', 'definite integral'),
      _K('lim', 'limit of | as x → ', 'limit'),
      _K('Σ', 'sum of | for n = 1 to ', 'sum'),
      _K('∞', '∞', 'infinity'),
      _K('dy/dx', 'dy/dx', 'dy by dx'),
      _K('f(x)', 'f(x) = ', 'f of x'),
      _K('dx', ' dx', 'd x'),
      _K('→', ' → ', 'tends to'),
      _K('′', '′', 'prime'),
      _K('θ', 'θ', 'theta'),
      _K('Solve', 'Solve ', 'solve', _Tone.word),
      _K('Factor', 'Factor ', 'factor', _Tone.word),
      _K('Expand', 'Expand ', 'expand', _Tone.word),
      _K('Simplify', 'Simplify ', 'simplify', _Tone.word),
      _K('(', '(', 'open bracket'),
      _K(')', ')', 'close bracket'),
      _K('<', ' < ', 'less than', _Tone.op),
      _K('>', ' > ', 'greater than', _Tone.op),
      _K('≤', ' ≤ ', 'less than or equal to', _Tone.op),
      _K('≥', ' ≥ ', 'greater than or equal to', _Tone.op),
      _K('≠', ' ≠ ', 'not equal to', _Tone.op),
      _K('±', '±', 'plus or minus', _Tone.op),
    ],
    KeypadMode.letters: [
      _K('a', 'a', 'a'),
      _K('b', 'b', 'b'),
      _K('c', 'c', 'c'),
      _K('d', 'd', 'd'),
      _K('k', 'k', 'k'),
      _K('m', 'm', 'm'),
      _K('n', 'n', 'n'),
      _K('p', 'p', 'p'),
      _K('q', 'q', 'q'),
      _K('r', 'r', 'r'),
      _K('s', 's', 's'),
      _K('t', 't', 't'),
      _K('u', 'u', 'u'),
      _K('v', 'v', 'v'),
      _K('w', 'w', 'w'),
      _K('x', 'x', 'x'),
      _K('y', 'y', 'y'),
      _K('z', 'z', 'z'),
      _K('α', 'α', 'alpha'),
      _K('β', 'β', 'beta'),
      _K('θ', 'θ', 'theta'),
      _K('λ', 'λ', 'lambda'),
      _K('μ', 'μ', 'mu'),
      _K('Δ', 'Δ', 'delta'),
    ],
  };

  @override
  State<ScientificKeypad> createState() => _ScientificKeypadState();
}

class _ScientificKeypadState extends State<ScientificKeypad> {
  KeypadMode _mode = KeypadMode.basic;

  void _type(_K k) {
    final caret = k.insert.indexOf('|');
    final text = k.insert.replaceAll('|', '');
    widget.onInsert(text, caret < 0 ? text.length : caret);
  }

  @override
  Widget build(BuildContext context) {
    const gap = ScientificKeypad.gap;
    final keys = ScientificKeypad._keys[_mode]!;
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: AppSegmented<KeypadMode>(
                options: ScientificKeypad.modeLabels,
                value: _mode,
                onChanged: (m) => setState(() => _mode = m),
              ),
            ),
            if (widget.onClose case final close?) ...[
              const SizedBox(width: gap),
              SizedBox(
                width: 52,
                height: 38,
                child: _PadKey(
                  semantics: 'Close calculator',
                  tone: _Tone.word,
                  onTap: close,
                  child: Icon(
                    CupertinoIcons.keyboard_chevron_compact_down,
                    size: 20,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        AnimatedSwitcher(
          duration: reduce
              ? Duration.zero
              : const Duration(milliseconds: 160),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          child: Column(
            key: ValueKey(_mode),
            children: [
              for (var row = 0; row < keys.length ~/ 6; row++) ...[
                if (row > 0) const SizedBox(height: gap),
                SizedBox(
                  height: ScientificKeypad.keyHeight,
                  child: Row(
                    children: [
                      for (var col = 0; col < 6; col++) ...[
                        if (col > 0) const SizedBox(width: gap),
                        Expanded(child: _keyFor(keys[row * 6 + col])),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: gap),
        // Same six columns as the grid, so the edges line up.
        SizedBox(
          height: ScientificKeypad.keyHeight,
          child: Row(
            children: [
              Expanded(
                child: _PadKey(
                  semantics: 'Move cursor left',
                  tone: _Tone.word,
                  repeat: true,
                  onTap: () => widget.onMoveCursor(-1),
                  child: _icon(CupertinoIcons.arrow_left),
                ),
              ),
              const SizedBox(width: gap),
              Expanded(
                child: _PadKey(
                  semantics: 'Move cursor right',
                  tone: _Tone.word,
                  repeat: true,
                  onTap: () => widget.onMoveCursor(1),
                  child: _icon(CupertinoIcons.arrow_right),
                ),
              ),
              const SizedBox(width: gap),
              Expanded(
                flex: 2,
                child: _PadKey(
                  semantics: 'Space',
                  tone: _Tone.word,
                  onTap: () => widget.onInsert(' ', 1),
                  child: _label('space', _Tone.word),
                ),
              ),
              const SizedBox(width: gap),
              Expanded(
                child: _PadKey(
                  semantics: 'Clear all',
                  tone: _Tone.word,
                  onTap: widget.onClear,
                  child: Text(
                    'AC',
                    style: AppTypography.body.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppColors.errorText,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: gap),
              Expanded(
                child: _PadKey(
                  semantics: 'Delete',
                  tone: _Tone.word,
                  repeat: true,
                  onTap: widget.onBackspace,
                  child: _icon(CupertinoIcons.delete_left),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _keyFor(_K k) => _PadKey(
    semantics: k.say,
    tone: k.tone,
    onTap: () => _type(k),
    child: _label(k.label, k.tone),
  );

  Widget _icon(IconData icon) =>
      Icon(icon, size: 20, color: AppColors.textPrimary);

  static Widget _label(String text, _Tone tone) {
    final style = switch (tone) {
      _Tone.digit => AppTypography.title3.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
      ),
      _Tone.op => AppTypography.title3.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: AppColors.primaryDark,
      ),
      _Tone.fn => AppTypography.body.copyWith(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
      ),
      _Tone.word => AppTypography.bodySecondary.copyWith(
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
      ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          text,
          maxLines: 1,
          style: style,
          textScaler: TextScaler.noScaling,
        ),
      ),
    );
  }
}

/// A keypad key: tinted by [tone], dips when pressed and, with [repeat],
/// keeps firing while held (delete, cursor moves).
class _PadKey extends StatefulWidget {
  final String semantics;
  final _Tone tone;
  final VoidCallback onTap;
  final bool repeat;
  final Widget child;

  const _PadKey({
    required this.semantics,
    required this.tone,
    required this.onTap,
    required this.child,
    this.repeat = false,
  });

  @override
  State<_PadKey> createState() => _PadKeyState();
}

class _PadKeyState extends State<_PadKey> {
  bool _down = false;
  Timer? _timer;

  void _press(bool down) {
    if (_down != down) setState(() => _down = down);
  }

  void _tap() {
    HapticFeedback.selectionClick();
    widget.onTap();
  }

  void _startRepeat() {
    _timer?.cancel();
    _tap();
    _timer = Timer.periodic(const Duration(milliseconds: 70), (_) => _tap());
  }

  void _stopRepeat() {
    _timer?.cancel();
    _timer = null;
    _press(false);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (fill, edge) = switch (widget.tone) {
      _Tone.digit => (AppColors.glassStrong, AppColors.glassEdge),
      _Tone.fn => (AppColors.glass, AppColors.glassEdge),
      _Tone.op => (
        AppColors.primaryLight,
        AppColors.primary.withValues(alpha: 0.28),
      ),
      _Tone.word => (AppColors.inkSoft, AppColors.glassEdge),
    };
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      label: widget.semantics,
      excludeSemantics: true,
      // excludeSemantics drops the detector's own tap action, so screen
      // readers need this one to press the key.
      onTap: _tap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _press(true),
        onTapUp: (_) => _press(false),
        onTapCancel: () => _press(false),
        onTap: _tap,
        onLongPressStart: widget.repeat ? (_) => _startRepeat() : null,
        onLongPressEnd: widget.repeat ? (_) => _stopRepeat() : null,
        onLongPressCancel: widget.repeat ? _stopRepeat : null,
        child: AnimatedScale(
          scale: _down && !reduce ? 0.94 : 1,
          duration: const Duration(milliseconds: 90),
          curve: Curves.easeOut,
          // Glass key: a bright specular rim along the top edge fading into
          // the hairline edge, over a softly lit fill, lifted by a shadow
          // that settles when the key is pressed.
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            padding: const EdgeInsets.all(1),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [AppColors.glassRimBright, edge],
                stops: const [0, 0.55],
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.glassShadow,
                  blurRadius: _down ? 2 : 8,
                  offset: Offset(0, _down ? 1 : 3),
                ),
              ],
            ),
            child: Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(11),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color.alphaBlend(AppColors.glassRimDim, fill),
                    fill,
                  ],
                ),
              ),
              foregroundDecoration: BoxDecoration(
                color: _down ? AppColors.inkSoft : null,
                borderRadius: BorderRadius.circular(11),
              ),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
