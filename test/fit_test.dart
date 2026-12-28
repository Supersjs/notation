import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/algebra/fit.dart';

/// Within [digits] significant digits of the certified [value].
Matcher certified(double value, [int digits = 8]) => closeTo(value, value.abs() * math.pow(10, -digits));

void main() {
  // Reference values: NIST Statistical Reference Datasets (https://www.itl.nist.gov/div898/strd/), certified values as published.

  test('a line: NIST StRD Norris', () {
    const x = [0.2, 337.4, 118.2, 884.6, 10.1, 226.5, 666.3, 996.3, 448.6, 777.0, 558.2, 0.4, 0.6, 775.5, 666.9, 338.0, 447.5, 11.6, 556.0, 228.1, 995.8, 887.6, 120.2, 0.3, 0.3, 556.8, 339.1, 887.2, 999.0, 779.0, 11.1, 118.3, 229.2, 669.1, 448.9, 0.5];
    const y = [0.1, 338.8, 118.1, 888.0, 9.2, 228.1, 668.5, 998.5, 449.1, 778.9, 559.2, 0.3, 0.1, 778.1, 668.8, 339.3, 448.9, 10.8, 557.7, 228.3, 998.0, 888.8, 119.6, 0.3, 0.6, 557.6, 339.3, 888.0, 998.5, 778.9, 10.2, 117.6, 228.9, 668.4, 449.2, 0.2];
    final fit = fitPoints(FitKind.line, x, y).fit!;
    expect(fit.values[0], certified(-0.262323073774029));
    expect(fit.values[1], certified(1.00211681802045));
    expect(fit.errors[0], certified(0.232818234301152));
    expect(fit.errors[1], certified(0.429796848199937E-03));
    expect(fit.r2, certified(0.999993745883712, 12));
    expect(fit.fromErrors, false);
    expect(fit.reducedChi2, null);
  });

  test('a polynomial: NIST StRD Pontius', () {
    // (forty loads: 150 000 to 3 000 000, twice over)
    final x = [for (var run = 0; run < 2; run++) for (var i = 1; i <= 20; i++) 150000.0 * i];
    const y = [0.11019, 0.21956, 0.32949, 0.43899, 0.54803, 0.65694, 0.76562, 0.87487, 0.98292, 1.09146, 1.20001, 1.30822, 1.41599, 1.52399, 1.63194, 1.73947, 1.84646, 1.95392, 2.06128, 2.16844, 0.11052, 0.22018, 0.32939, 0.43886, 0.54798, 0.65739, 0.76596, 0.87474, 0.98300, 1.09150, 1.20004, 1.30818, 1.41613, 1.52408, 1.63159, 1.73965, 1.84696, 1.95445, 2.06177, 2.16829];
    final fit = fitPoints(FitKind.polynomial, x, y, degree: 2).fit!;
    expect(fit.values[0], certified(0.673565789473684E-03, 7));
    expect(fit.values[1], certified(0.732059160401003E-06, 7));
    expect(fit.values[2], certified(-0.316081871345029E-14, 7));
    expect(fit.errors[0], certified(0.107938612033077E-03, 7));
    expect(fit.errors[1], certified(0.157817399981659E-09, 7));
    expect(fit.errors[2], certified(0.486652849992036E-16, 7));
    expect(fit.r2, certified(0.999999900178537, 10));
  });

  test('a power law: NIST StRD DanWood', () {
    const x = [1.309, 1.471, 1.490, 1.565, 1.611, 1.680];
    const y = [2.138, 3.421, 3.597, 4.340, 4.882, 5.660];
    final fit = fitPoints(FitKind.power, x, y).fit!;
    expect(fit.values[0], certified(7.6886226176E-01, 6));
    expect(fit.values[1], certified(3.8604055871, 6));
    expect(fit.errors[0], certified(1.8281973860E-02, 5));
    expect(fit.errors[1], certified(5.1726610913E-02, 5));
    expect(fit.residuals.fold(0.0, (s, r) => s + r * r), certified(4.3173084083E-03, 6));
  });

  test('the search for a curve: NIST StRD Misra1a, from its first start', () {
    const y = [10.07, 14.73, 17.94, 23.93, 29.61, 35.18, 40.02, 44.82, 50.76, 55.05, 61.01, 66.40, 75.47, 81.78];
    const x = [77.6, 114.9, 141.1, 190.8, 239.9, 289.0, 332.8, 378.4, 434.8, 477.3, 536.8, 593.1, 689.1, 760.0];
    final found = fitCurve(
      [500, 0.0001],
      y,
      List.filled(y.length, 1.0),
      (p, i) => p[0] * (1 - math.exp(-p[1] * x[i])),
      (p, i) => [1 - math.exp(-p[1] * x[i]), p[0] * x[i] * math.exp(-p[1] * x[i])],
    );
    var rss = 0.0;
    for (var i = 0; i < y.length; i++) {
      rss += math.pow(y[i] - found.values![0] * (1 - math.exp(-found.values![1] * x[i])), 2);
    }
    final s2 = rss / (y.length - 2);
    expect(found.values![0], certified(2.3894212918E+02, 6));
    expect(found.values![1], certified(5.5015643181E-04, 6));
    expect(math.sqrt(found.covariance![0][0] * s2), certified(2.7070075241, 5));
    expect(math.sqrt(found.covariance![1][1] * s2), certified(7.2668688436E-06, 5));
    expect(rss, certified(1.2455138894E-01, 8));
  });

  test('an exponential is fitted to the values, not to their logarithms', () {
    // (worked out apart, by Gauss-Newton)
    final fit = fitPoints(FitKind.exponential, [0, 1, 2, 3, 4], [2.0, 2.7, 3.8, 5.3, 7.1]).fit!;
    expect(fit.values[0], certified(2.009378128, 6));
    expect(fit.values[1], certified(0.3172753944, 6));
    expect(fit.errors[0], certified(0.040895125, 4));
    expect(fit.errors[1], certified(0.006190062, 4));
    // a falling one below zero
    final down = fitPoints(FitKind.exponential, [0, 1, 2], [-8, -4, -2]).fit!;
    expect(down.values[0], closeTo(-8, 1e-8));
    expect(down.values[1], closeTo(-math.ln2, 1e-8));
  });

  test('the pendulum of the board: errors of the points are taken as absolute', () {
    final fit = fitPoints(FitKind.line, [0.2, 0.4, 0.6, 0.8, 1.0], [0.81, 1.60, 2.43, 3.20, 4.04], sigma: List.filled(5, 0.12)).fit!;
    // by hand: Sxx = 0.4, k = 1.612/0.4, sigma(k) = 0.12/sqrt(0.4), sigma(c) = 0.12*sqrt(1/5 + 0.36/0.4)
    expect(fit.values[1], closeTo(4.03, 1e-12));
    expect(fit.values[0], closeTo(2.416 - 4.03 * 0.6, 1e-12));
    expect(fit.errors[1], closeTo(0.12 / math.sqrt(0.4), 1e-12));
    expect(fit.errors[0], closeTo(0.12 * math.sqrt(1.1), 1e-12));
    expect(fit.covariance[0][1], closeTo(-0.6 * 0.0144 / 0.4, 1e-12));
    expect(fit.fromErrors, true);
    expect(fit.r2! > 0.9995, true);
    final k = fit.values[1], g = 4 * math.pi * math.pi / k;
    expect(g.toStringAsFixed(2), '9.80');
    expect((g * fit.errors[1] / k).toStringAsFixed(2), '0.46');
  });

  test('weights pull the fit to the points that are sure', () {
    // by hand, weights 1, 1, 1/4: sums w 9/4, wx 3/2, wy 2, wxx 2, wxy 3, so the slope is (27/4 - 3) / (9/2 - 9/4) = 5/3 and the
    // intercept (4 - 9/2) / (9/4) = -2/9; the residuals 2/9, -4/9 and 8/9 give chi squared 4/81 + 16/81 + 16/81 = 4/9
    final fit = fitPoints(FitKind.line, [0, 1, 2], [0, 1, 4], sigma: [1, 1, 2]).fit!;
    expect(fit.values[0], closeTo(-2 / 9, 1e-12));
    expect(fit.values[1], closeTo(5 / 3, 1e-12));
    expect(fit.reducedChi2, closeTo(4 / 9, 1e-12));
    // one point without an error: none is used
    expect(fitPoints(FitKind.line, [0, 1, 2], [0, 1, 4], sigma: [1, null, 2]).fit!.fromErrors, false);
  });

  test('no numbers where there is no fit', () {
    FitFailure? why(FitKind kind, List<double> x, List<double> y, {List<double>? sigma, int degree = 2}) => fitPoints(kind, x, y, sigma: sigma, degree: degree).failure;
    expect(why(FitKind.line, [1], [2]), FitFailure.tooFewPoints);
    expect(why(FitKind.line, [1, 2], [2, 3]), FitFailure.tooFewPoints);
    // (with errors, as many points as parameters are enough)
    expect(why(FitKind.line, [1, 2], [2, 3], sigma: [0.1, 0.1]), null);
    expect(why(FitKind.line, [1, 1, 1], [1, 2, 3]), FitFailure.sameX);
    expect(why(FitKind.polynomial, [1, 1, 2, 2], [1, 2, 3, 4], degree: 2), FitFailure.sameX);
    expect(why(FitKind.power, [0, 1, 2], [1, 2, 3]), FitFailure.needsPositiveX);
    expect(why(FitKind.exponential, [0, 1, 2], [0, 0, 1]), FitFailure.needsOneSign);
  });
}
