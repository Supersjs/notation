/// A value with what is not known of it, carried through + - * / by the derivatives (linear propagation of independent errors).
///
/// Not the uncertainties themselves are carried but what each measurement contributes to them ([parts]: the derivative by that
/// measurement times its error, under a name for the measurement). So a measurement used twice counts once: x - x is 0 ± 0, and two
/// results worked from the same measurement stay tied to each other.
library;

import 'dart:math' as math;

class Uncertain {
  final double value;

  /// Contributions by measurement; empty for an exact number.
  final Map<int, double> parts;

  const Uncertain(this.value, [this.parts = const {}]);

  /// A measurement called [source] with the standard error [error].
  Uncertain.measured(this.value, double error, int source) : parts = {source: error};

  /// Whether anything it was worked from had an error.
  bool get isMeasured => parts.isNotEmpty;

  double get error {
    final e = math.sqrt(parts.values.fold(0.0, (s, p) => s + p * p));
    // (what is left of contributions that cancel)
    return e <= 1e-12 * value.abs() ? 0 : e;
  }

  /// The contributions of f(a, b) with [da] = ∂f/∂a and [db] = ∂f/∂b.
  Map<int, double> _with(Uncertain other, double da, double db) {
    if (parts.isEmpty && other.parts.isEmpty) return const {};
    final out = {for (final e in parts.entries) e.key: e.value * da};
    for (final e in other.parts.entries) {
      out[e.key] = (out[e.key] ?? 0) + e.value * db;
    }
    return out;
  }

  Uncertain operator +(Uncertain o) => Uncertain(value + o.value, _with(o, 1, 1));
  Uncertain operator -(Uncertain o) => Uncertain(value - o.value, _with(o, 1, -1));
  Uncertain operator *(Uncertain o) => Uncertain(value * o.value, _with(o, o.value, value));
  Uncertain operator /(Uncertain o) => Uncertain(value / o.value, _with(o, 1 / o.value, -value / (o.value * o.value)));
  Uncertain operator -() => Uncertain(-value, {for (final e in parts.entries) e.key: -e.value});

  /// The same uncertainty about another value (a rounded one).
  Uncertain at(double other) => Uncertain(other, parts);
}

/// [value] and [error] as they are written: the error to two digits (one when the second is a zero), the value to the same place.
/// Numbers too long to be read that way get a power of ten: `(1.234 ± 0.012)e7`.
(String value, String error) roundedWithError(double value, double error) {
  if (!value.isFinite || !error.isFinite) return ('$value', '$error');
  if (error <= 0) {
    final s = value == value.roundToDouble() && value.abs() < 1e15 ? value.toInt().toString() : double.parse(value.toStringAsPrecision(10)).toString();
    return (s, '0');
  }
  // the place of the last digit shown, as a power of ten
  var place = _exponent(error) - 1;
  var digits = (error / math.pow(10, place)).round();
  if (digits >= 100) {
    place++;
    digits = (error / math.pow(10, place)).round();
  }
  if (digits % 10 == 0) place++;
  final power = _power(value, error);
  final scale = math.pow(10, power).toDouble();
  final decimals = math.max(0, power - place);
  String write(double v) {
    final step = math.pow(10, place - power).toDouble();
    final s = place - power > 0 ? ((v / scale / step).round() * step).round().toString() : (v / scale).toStringAsFixed(math.min(20, decimals));
    return RegExp(r'^-0(\.0*)?$').hasMatch(s) ? s.substring(1) : s;
  }

  return (write(value), write(error));
}

int _exponent(double v) => v == 0 ? 0 : (math.log(v.abs()) / math.ln10 + 1e-12).floor();

/// The power of ten taken out in front: 0 for numbers that are read as they are.
int _power(double value, double error) {
  final e = _exponent(math.max(value.abs(), error));
  return e >= 6 || e <= -5 ? e : 0;
}

/// `4.20 ± 0.15`, or `(4.20 ± 0.15)e7`.
String writeUncertain(double value, double error) {
  final (v, e) = roundedWithError(value, error);
  final power = error > 0 && value.isFinite && error.isFinite ? _power(value, error) : 0;
  return power == 0 ? '$v ± $e' : '($v ± $e)e$power';
}
