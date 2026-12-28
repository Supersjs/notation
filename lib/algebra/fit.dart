/// Least-squares fits of a line, a polynomial, an exponential or a power law to measured points, with the uncertainties of the
/// parameters. Pure Dart.
///
/// With an error given for every point (all above zero) each point weighs 1/error² and the errors are taken as absolute: the
/// uncertainties of the parameters follow from them alone. Without, all points weigh the same and the uncertainties come from the
/// scatter about the fit. [FitResult.fromErrors] says which it was.
///
/// Exponentials `a·e^(bx)` and power laws `a·x^b` are fitted to the values themselves (Levenberg-Marquardt), starting from the straight
/// line through the logarithms: that line alone weighs small values far too much.
library;

import 'dart:math' as math;

enum FitKind {
  line,
  polynomial,
  exponential,
  power;

  /// How many numbers a fit of this kind (of [degree] for a polynomial) has to find.
  int parameters([int degree = 2]) => this == FitKind.polynomial ? degree + 1 : 2;
}

const maxFitDegree = 5;

/// Why there are no numbers.
enum FitFailure {
  /// Fewer points than parameters (one more is needed without errors: the scatter is where the uncertainties come from).
  tooFewPoints,

  /// The x values do not differ enough to tell the parameters apart.
  sameX,

  /// A power law needs x above zero.
  needsPositiveX,

  /// An exponential or power law needs at least two values of one sign to start from.
  needsOneSign,

  /// The search for the best curve did not settle.
  noConvergence,

  /// The numbers are too large to be worked with.
  overflow,
}

class FitResult {
  final FitKind kind;

  /// Of a polynomial (1 for a line).
  final int degree;

  /// A line and a polynomial: c0 + c1·x + ... (intercept first). Exponential and power: a, b.
  final List<double> values;

  /// The standard uncertainty of each of [values].
  final List<double> errors;
  final List<List<double>> covariance;

  /// The share of the spread of y that the fit explains; null when y does not vary.
  final double? r2;

  /// Chi squared per degree of freedom; null without errors of the points, or when there is no degree of freedom.
  final double? reducedChi2;

  /// y - fit at each point, in their order.
  final List<double> residuals;

  /// Whether [errors] follow from the errors of the points (else from the scatter).
  final bool fromErrors;

  const FitResult({required this.kind, this.degree = 1, required this.values, required this.errors, required this.covariance, required this.r2, required this.reducedChi2, required this.residuals, required this.fromErrors});

  double at(double x) => switch (kind) {
        FitKind.line || FitKind.polynomial => _horner(values, x),
        FitKind.exponential => values[0] * math.exp(values[1] * x),
        FitKind.power => values[0] * math.pow(x, values[1]),
      };

  int get points => residuals.length;
}

double _horner(List<double> c, double x) => c.reversed.fold(0.0, (sum, a) => sum * x + a);

/// The fit of [x], [y] (of the same length), or why there is none. [sigma] are the errors of y; when any is missing or not above zero
/// none of them is used.
({FitResult? fit, FitFailure? failure}) fitPoints(FitKind kind, List<double> x, List<double> y, {List<double?>? sigma, int degree = 2}) {
  ({FitResult? fit, FitFailure? failure}) no(FitFailure f) => (fit: null, failure: f);
  final n = math.min(x.length, y.length);
  final weighted = sigma != null && sigma.length >= n && sigma.take(n).every((s) => s != null && s > 0 && s.isFinite);
  final d = kind == FitKind.line ? 1 : (kind == FitKind.polynomial ? degree.clamp(1, maxFitDegree) : 1);
  final count = d + 1;
  if (n < count || (!weighted && n == count)) return no(FitFailure.tooFewPoints);
  final w = [for (var i = 0; i < n; i++) weighted ? 1 / sigma[i]! : 1.0];
  final xs = x.sublist(0, n), ys = y.sublist(0, n);
  if (xs.toSet().length < count) return no(FitFailure.sameX);
  if (kind == FitKind.power && xs.any((v) => v <= 0)) return no(FitFailure.needsPositiveX);

  final List<double> values;
  List<List<double>> covariance;
  if (kind == FitKind.line || kind == FitKind.polynomial) {
    final design = [for (var i = 0; i < n; i++) [for (var k = 0, p = 1.0; k < count; k++, p *= xs[i]) p * w[i]]];
    final solved = _leastSquares(design, [for (var i = 0; i < n; i++) ys[i] * w[i]]);
    if (solved == null) return no(FitFailure.sameX);
    values = solved.values;
    covariance = solved.covariance;
  } else {
    // (worked in x about its middle, so that the two parameters can be told apart; put back at the end)
    final power = kind == FitKind.power;
    final u = power ? [for (final v in xs) math.log(v)] : xs;
    final middle = u.reduce((a, b) => a + b) / n;
    final t = [for (final v in u) v - middle];
    final sign = ys.where((v) => v > 0).length >= ys.where((v) => v < 0).length ? 1.0 : -1.0;
    final usable = [for (var i = 0; i < n; i++) if (ys[i] * sign > 0) i];
    if ({for (final i in usable) t[i]}.length < 2) return no(FitFailure.needsOneSign);
    final start = _leastSquares([for (final i in usable) [1.0, t[i]]], [for (final i in usable) math.log(ys[i] * sign)]);
    if (start == null) return no(FitFailure.sameX);
    final found = fitCurve(
      [sign * math.exp(start.values[0]), start.values[1]],
      ys,
      w,
      (p, i) => p[0] * math.exp(p[1] * t[i]),
      (p, i) {
        final e = math.exp(p[1] * t[i]);
        return [e, p[0] * t[i] * e];
      },
    );
    if (found.failure != null) return no(found.failure!);
    // a·e^(b·u) = A·e^(b·(u - middle))  =>  a = A·e^(-b·middle)
    final big = found.values![0], b = found.values![1];
    final shift = math.exp(-b * middle), a = big * shift;
    final jacobian = [
      [shift, -middle * a],
      [0.0, 1.0],
    ];
    values = [a, b];
    covariance = _sandwich(jacobian, found.covariance!);
  }

  double model(int i) => switch (kind) {
        FitKind.line || FitKind.polynomial => _horner(values, xs[i]),
        FitKind.exponential => values[0] * math.exp(values[1] * xs[i]),
        FitKind.power => values[0] * math.pow(xs[i], values[1]),
      };
  final residuals = [for (var i = 0; i < n; i++) ys[i] - model(i)];
  var chi = 0.0, mean = 0.0, total = 0.0, weight = 0.0;
  for (var i = 0; i < n; i++) {
    chi += math.pow(residuals[i] * w[i], 2);
    mean += w[i] * w[i] * ys[i];
    weight += w[i] * w[i];
  }
  mean /= weight;
  for (var i = 0; i < n; i++) {
    total += math.pow((ys[i] - mean) * w[i], 2);
  }
  final free = n - count;
  if (!weighted) covariance = [for (final row in covariance) [for (final v in row) v * chi / free]];
  final errors = [for (var k = 0; k < count; k++) math.sqrt(math.max(0, covariance[k][k]))];
  if ([...values, ...errors].any((v) => !v.isFinite)) return no(FitFailure.overflow);
  return (
    fit: FitResult(
      kind: kind,
      degree: d,
      values: values,
      errors: errors,
      covariance: covariance,
      r2: total > 0 ? 1 - chi / total : null,
      reducedChi2: weighted && free > 0 ? chi / free : null,
      residuals: residuals,
      fromErrors: weighted,
    ),
    failure: null,
  );
}

/// The parameters of a curve [value] (at point i) that lie closest to [y], point i weighing w[i]², searched from [start] with the
/// derivatives [slope] (Levenberg-Marquardt). The covariance is that of errors 1/w; the caller scales it when the weights mean nothing.
({List<double>? values, List<List<double>>? covariance, FitFailure? failure}) fitCurve(
  List<double> start,
  List<double> y,
  List<double> w,
  double Function(List<double> p, int i) value,
  List<double> Function(List<double> p, int i) slope,
) {
  ({List<double>? values, List<List<double>>? covariance, FitFailure? failure}) no(FitFailure f) => (values: null, covariance: null, failure: f);
  final n = y.length;
  double misfit(List<double> p) {
    var s = 0.0;
    for (var i = 0; i < n; i++) {
      s += math.pow((y[i] - value(p, i)) * w[i], 2);
    }
    return s.isNaN ? double.infinity : s;
  }

  List<List<double>> jacobian(List<double> p) => [for (var i = 0; i < n; i++) [for (final v in slope(p, i)) v * w[i]]];
  var p = [...start];
  var best = misfit(p);
  if (!best.isFinite) return no(FitFailure.overflow);
  var damping = 1e-3;
  var settled = false;
  for (var round = 0; round < 500 && !settled; round++) {
    final j = jacobian(p);
    final r = [for (var i = 0; i < n; i++) (y[i] - value(p, i)) * w[i]];
    // (the damped step is the least squares of the Jacobian with a row for each parameter that holds it back)
    final scale = [for (var k = 0; k < p.length; k++) math.sqrt(j.fold(0.0, (s, row) => s + row[k] * row[k]))];
    final held = [
      ...j,
      for (var k = 0; k < p.length; k++) [for (var c = 0; c < p.length; c++) c == k ? math.sqrt(damping) * scale[k] : 0.0],
    ];
    final step = _leastSquares(held, [...r, for (var k = 0; k < p.length; k++) 0.0])?.values;
    if (step == null) return no(FitFailure.noConvergence);
    final next = [for (var k = 0; k < p.length; k++) p[k] + step[k]];
    final got = misfit(next);
    if (got <= best) {
      // (converged: the step no longer moves the parameters)
      settled = [for (var k = 0; k < p.length; k++) step[k].abs() <= 1e-10 * (p[k].abs() + 1e-10)].every((v) => v) || best - got <= 1e-15 * best;
      p = next;
      best = got;
      damping = math.max(1e-12, damping / 10);
    } else {
      damping *= 10;
      // (no step in any length makes it better: this is the bottom, if the slope is flat there)
      if (damping > 1e12) settled = true;
    }
  }
  if (!settled) return no(FitFailure.noConvergence);
  final at = _leastSquares(jacobian(p), List.filled(n, 0.0));
  if (at == null) return no(FitFailure.noConvergence);
  return (values: p, covariance: at.covariance, failure: null);
}

List<List<double>> _sandwich(List<List<double>> j, List<List<double>> c) => [
      for (var a = 0; a < j.length; a++)
        [
          for (var b = 0; b < j.length; b++)
            [for (var k = 0; k < c.length; k++) for (var l = 0; l < c.length; l++) j[a][k] * c[k][l] * j[b][l]].fold(0.0, (s, v) => s + v),
        ],
    ];

/// The x that makes |a·x - b| smallest, with (aᵀa)⁻¹; by Householder reflections of the columns scaled to one length, which keeps the
/// digits a normal equation would lose. Null when the columns do not differ enough.
({List<double> values, List<List<double>> covariance})? _leastSquares(List<List<double>> a, List<double> b) {
  final rows = a.length, cols = a.first.length;
  if (rows < cols) return null;
  final scale = [for (var k = 0; k < cols; k++) math.sqrt(a.fold(0.0, (s, r) => s + r[k] * r[k]))];
  if (scale.any((s) => s == 0 || !s.isFinite)) return null;
  final m = [for (final r in a) [for (var k = 0; k < cols; k++) r[k] / scale[k]]];
  final v = [...b];
  for (var k = 0; k < cols; k++) {
    var norm = 0.0;
    for (var i = k; i < rows; i++) {
      norm += m[i][k] * m[i][k];
    }
    norm = math.sqrt(norm);
    if (norm < 1e-10) return null;
    final alpha = m[k][k] > 0 ? -norm : norm;
    final u = [for (var i = k; i < rows; i++) m[i][k]];
    u[0] -= alpha;
    final uu = u.fold(0.0, (s, x) => s + x * x);
    if (uu == 0) continue;
    void reflect(double Function(int i) get, void Function(int i, double x) set) {
      var dot = 0.0;
      for (var i = k; i < rows; i++) {
        dot += u[i - k] * get(i);
      }
      final f = 2 * dot / uu;
      for (var i = k; i < rows; i++) {
        set(i, get(i) - f * u[i - k]);
      }
    }

    for (var c = k; c < cols; c++) {
      reflect((i) => m[i][c], (i, x) => m[i][c] = x);
    }
    reflect((i) => v[i], (i, x) => v[i] = x);
  }
  final x = List<double>.filled(cols, 0);
  for (var k = cols - 1; k >= 0; k--) {
    var s = v[k];
    for (var c = k + 1; c < cols; c++) {
      s -= m[k][c] * x[c];
    }
    x[k] = s / m[k][k];
  }
  // the inverse of R, then R⁻¹·R⁻ᵀ
  final inverse = [for (var i = 0; i < cols; i++) List<double>.filled(cols, 0)];
  for (var c = 0; c < cols; c++) {
    for (var k = c; k >= 0; k--) {
      var s = k == c ? 1.0 : 0.0;
      for (var i = k + 1; i <= c; i++) {
        s -= m[k][i] * inverse[i][c];
      }
      inverse[k][c] = s / m[k][k];
    }
  }
  return (
    values: [for (var k = 0; k < cols; k++) x[k] / scale[k]],
    covariance: [
      for (var i = 0; i < cols; i++)
        [for (var j = 0; j < cols; j++) [for (var k = 0; k < cols; k++) inverse[i][k] * inverse[j][k]].fold(0.0, (s, v) => s + v) / (scale[i] * scale[j])],
    ],
  );
}
