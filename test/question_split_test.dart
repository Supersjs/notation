import 'package:flutter_test/flutter_test.dart';
import 'package:notes/pdf/question_split.dart';

/// A page of lines: each is (words, left, top); a line is as wide as its words would be and 0.02 high.
List<SheetLine> page(List<(String, double, double)> lines, {double? width}) => [
      for (final (text, left, top) in lines) SheetLine(text, left: left, top: top, right: width != null ? left + width : (left + text.length * 0.012).clamp(0.0, 0.95), bottom: top + 0.02),
    ];

List<String> labels(SheetSplit s) => [for (final c in s.cuts) c.label];

void main() {
  test('English: problems with points, sub-parts and a list inside', () {
    final s = splitSheet([
      page([
        ('Linear Algebra, Problem Set 4', 0.1, 0.05),
        ('Hand in by Monday.', 0.1, 0.09),
        ('Problem 1 (6 points)', 0.1, 0.16),
        ('Show that the following hold:', 0.1, 0.20),
        ('1. the trace is linear', 0.16, 0.24),
        ('2. the trace of AB is that of BA', 0.16, 0.28),
        ('Problem 2 [10 marks]', 0.1, 0.40),
        ('(a) Compute the determinant.', 0.12, 0.44),
        ('(b) Use Problem 1 to find the trace.', 0.12, 0.48),
      ]),
      page([
        ('Problem 3', 0.1, 0.06),
        ('(a) Prove it. (2 points)', 0.12, 0.10),
        ('(b) Disprove the converse. (3 points)', 0.12, 0.14),
      ]),
    ]);
    expect(labels(s), ['1', '2', '3']);
    expect(s.recognised, isTrue);
    expect([for (final c in s.cuts) c.points], [6, 10, 5]);
    expect(s.cuts.last.page, 1);
  });

  test('German: Aufgabe, a header on every page and formula numbers', () {
    final s = splitSheet([
      page([
        ('Analysis II - Übungsblatt 7', 0.1, 0.03),
        ('Aufgabe 1 (4 P.)', 0.1, 0.15),
        ('Berechnen Sie das Integral', 0.1, 0.19),
        ('(1)', 0.85, 0.23),
        ('Aufgabe 2 (6 P.)', 0.1, 0.45),
        ('Zeigen Sie mit Aufgabe 1, dass', 0.1, 0.49),
        ('2.5 die Konstante ist.', 0.1, 0.53),
        ('1', 0.5, 0.95),
      ]),
      page([
        ('Analysis II - Übungsblatt 7', 0.1, 0.03),
        ('Aufgabe 3 (3+4 Punkte)', 0.1, 0.10),
        ('2', 0.5, 0.95),
      ]),
    ]);
    expect(labels(s), ['1', '2', '3']);
    expect([for (final c in s.cuts) c.points], [4, 6, 7]);
  });

  test('French: exercices numbered on from the last sheet', () {
    final s = splitSheet([
      page([
        ('Feuille d\'exercices 3', 0.1, 0.05),
        ('Exercice 9.', 0.1, 0.15),
        ('Soit f une fonction continue.', 0.1, 0.19),
        ('Exercice 10.', 0.1, 0.40),
        ('Exercice 11 : Les suites', 0.1, 0.60),
      ]),
    ]);
    expect(labels(s), ['9', '10', '11']);
    expect(s.recognised, isTrue);
  });

  test('Spanish: a sheet number in the title does not count as an exercise', () {
    final s = splitSheet([
      page([
        ('Ejercicio 4', 0.3, 0.04),
        ('Ejercicio 1. Demuestre que', 0.1, 0.15),
        ('Ejercicio 2. Calcule (5 puntos)', 0.1, 0.35),
        ('Ejercicio 3. Halle', 0.1, 0.55),
      ]),
    ]);
    expect(labels(s), ['1', '2', '3']);
  });

  test('Italian: bare numbers with sub-parts, lists further in', () {
    final s = splitSheet([
      page([
        ('Foglio di esercizi 2', 0.1, 0.05),
        ('1. Calcolare il limite (8 punti)', 0.1, 0.15),
        ('1) si usi la regola', 0.18, 0.19),
        ('2) si semplifichi', 0.18, 0.23),
        ('2 (a) Studiare la funzione (6 punti)', 0.1, 0.40),
        ('2 (b) Disegnare il grafico', 0.1, 0.50),
        ('3. Integrare (6 punti)', 0.1, 0.70),
      ]),
    ]);
    expect(labels(s), ['1', '2', '3']);
    expect(s.recognised, isTrue);
    expect([for (final c in s.cuts) c.points], [8, 6, 6]);
  });

  test('questions with a title after the number, and running text that starts with the word', () {
    final s = splitSheet([
      page([
        ('Question 1 Kinematics', 0.1, 0.1),
        ('A ball is thrown. See also', 0.1, 0.14),
        ('Question 2 shows that this is so.', 0.1, 0.18),
        ('Question 2 Forces', 0.1, 0.5),
      ]),
    ]);
    expect(labels(s), ['1', '2']);
    expect(s.cuts[1].y, closeTo(0.492, 1e-9));
  });

  test('a scan gets one problem for each page', () {
    final s = splitSheet([<SheetLine>[], <SheetLine>[], <SheetLine>[]]);
    expect(labels(s), ['1', '2', '3']);
    expect([for (final c in s.cuts) c.page], [0, 1, 2]);
    expect(s.recognised, isFalse);
  });

  test('two columns are read one after the other', () {
    final left = [('Exercise 1.', 0.06, 0.10), for (var i = 0; i < 6; i++) ('some words of the first', 0.06, 0.14 + i * 0.04), ('Exercise 2.', 0.06, 0.50)];
    final right = [('Exercise 3.', 0.55, 0.10), for (var i = 0; i < 6; i++) ('some words of the third', 0.55, 0.14 + i * 0.04), ('Exercise 4.', 0.55, 0.60)];
    final s = splitSheet([page([...left, ...right], width: 0.38)]);
    expect(labels(s), ['1', '2', '3', '4']);
    expect([for (final c in s.cuts) c.column], [0, 0, 1, 1]);
    // the second goes to the foot of its column and no further
    expect(problemAreas(s.cuts, 1, 1).length, 1);
    expect(problemAreas(s.cuts, 1, 1).single.right, 0.5);
    expect(problemAt(s.cuts, 0, 0.3, column: 1), 2);
  });

  test('a lecture page with a numbered list is no sheet', () {
    final s = splitSheet([
      page([('Three facts about groups', 0.1, 0.05), ('1. There is a unit.', 0.1, 0.2), ('2. Each has an inverse.', 0.1, 0.3), ('3. It is associative.', 0.1, 0.4)]),
    ]);
    expect(s.recognised, isFalse);
    expect(splitSheet([page([('Some words and no numbers at all', 0.1, 0.2)])]).cuts, isEmpty);
  });

  test('the words and the areas of a problem that goes over a page', () {
    final pages = [
      page([('Problem 1', 0.1, 0.1), ('alpha', 0.1, 0.2), ('Problem 2', 0.1, 0.8)]),
      page([('beta', 0.1, 0.1), ('Problem 3', 0.1, 0.5)]),
    ];
    final cuts = splitSheet(pages).cuts;
    expect(problemText(pages, cuts, 1), 'Problem 2\nbeta');
    final areas = problemAreas(cuts, 1, 2);
    expect([for (final a in areas) a.page], [0, 1]);
    expect(areas.last.bottom, closeTo(cuts[2].y, 1e-9));
  });

  test('cuts are added, dragged and removed by hand', () {
    var cuts = [const SheetCut(page: 0, y: 0, label: '1'), const SheetCut(page: 1, y: 0, label: '2')];
    cuts = addCut(cuts, const SheetCut(page: 0, y: 0.5, label: '3'));
    expect([for (final c in cuts) c.label], ['1', '3', '2']);
    expect(addCut(cuts, const SheetCut(page: 0, y: 0.505)), cuts);
    expect(moveCut(cuts, 1, -1)[1].y, closeTo(minCutGap, 1e-9));
    expect(moveCut(cuts, 1, 0.7)[1].y, 0.7);
    expect([for (final c in removeCut(cuts, 1)) c.label], ['1', '2']);
  });
}
