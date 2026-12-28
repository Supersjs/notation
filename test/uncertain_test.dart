import 'package:flutter_test/flutter_test.dart';
import 'package:notes/algebra/uncertain.dart';
import 'package:notes/markdown/markdown_table.dart';
import 'package:notes/markdown/table_formulas.dart';

void main() {
  test('a measured cell is read with its sign, decimal comma and unit', () {
    for (final text in ['4.2 ± 0.1', '4.2+-0.1', '4,2 +/- 0,1', '4.2 cm ± 0.1 cm', '(4.2 ± 0.1) cm', '4.2 ± 0.1 cm']) {
      final m = parseMeasured(text)!;
      expect((m.value, m.error), (4.2, 0.1), reason: text);
      expect(m.unit, text.contains('cm') ? 'cm' : '', reason: text);
    }
    expect(parseMeasured('−3 ± 2 %')!.error, closeTo(0.06, 1e-12));
    expect(parseMeasured('(1.5 ± 0.2)e7')!.value, 1.5e7);
    expect(parseMeasured('1.5e-3 m ± 1e-4 m')!.error, 1e-4);
    for (final text in ['4.2', '± 0.1', 'a ± b', '4.2 ± -1', '1 ± 2 ± 3', '']) {
      expect(parseMeasured(text), null, reason: text);
    }
  });

  List<String> row(List<String> formulas) => worked([
        ['x', 'y', ...List.filled(formulas.length, 'f')],
        ['4.2 ± 0.1', '2 ± 0.2', ...formulas],
      ])[1].sublist(2);

  test('formulas carry the errors on, worked out by hand', () {
    expect(row(['=A2+B2', '=A2-B2', '=A2*B2', '=A2/B2']), ['6.20 ± 0.22', '2.20 ± 0.22', '8.40 ± 0.86', '2.10 ± 0.22']);
    expect(row(['=2*A2', '=A2+1']), ['8.4 ± 0.2', '5.2 ± 0.1']);
  });

  test('a measurement used twice counts once', () {
    expect(row(['=A2-A2', '=A2/A2', '=A2+A2']), ['0 ± 0', '1 ± 0', '8.4 ± 0.2']);
    // through another formula too
    expect(row(['=A2+B2', '=C2-B2']), ['6.20 ± 0.22', '4.2 ± 0.1']);
  });

  test('over a range, and unrounded underneath', () {
    final sheet = TableSheet([
      ['v', 'mean'],
      ['4.2 ± 0.1', '=AVERAGE(A2:A3)'],
      ['4.4 ± 0.1', '=COUNT(A2:A3)'],
    ]);
    expect(sheet.display(1, 1), '4.300 ± 0.071');
    expect(sheet.display(2, 1), '2');
    expect(sheet.number(1, 1)!.error, closeTo(0.0707106781, 1e-9));
    expect(sheet.number(0, 0), null);
  });

  test('rounding: the error to two digits or one, the value to the same place', () {
    expect(writeUncertain(9.796, 0.461), '9.80 ± 0.46');
    expect(writeUncertain(-0.002, 0.1259), '0.00 ± 0.13');
    expect(writeUncertain(12345, 230), '12350 ± 230');
    expect(writeUncertain(999.6, 0.996), '1000 ± 1');
    expect(writeUncertain(12345678, 120000), '(1.235 ± 0.012)e7');
    expect(parseMeasured(writeUncertain(12345678, 120000))!.value, 1.235e7);
    // (a number so small that it is itself written with a power)
    expect(parseMeasured('0.0000001e3 ± 0.00000002e3')!.value, 1e-4);
  });

  test('a column of measured values sorts by value', () {
    final sorted = sortedTable([
      ['v'],
      ['10 ± 1'],
      ['9 ± 1'],
    ], 0);
    expect(sorted[1][0], '9 ± 1');
  });
}
