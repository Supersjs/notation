import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/graph/concept_merge.dart';
import 'package:notes/graph/concept_model.dart';

/// A unit vector at [degrees], so that the cosine between two is that of the angle between them.
Float32List _at(double degrees) => Float32List.fromList([math.cos(degrees * math.pi / 180), math.sin(degrees * math.pi / 180)]);

ConceptMention _m(String note, String name, {String definition = '', double? angle}) =>
    ConceptMention(noteId: note, name: name, definition: definition, quote: name, vector: angle == null ? null : _at(angle));

List<(String, String, int)> _shape(List<Concept> concepts) => [for (final c in concepts) (c.key, c.name, c.mentions.length)];

void main() {
  test('a plural is the same only when the singular is written too', () {
    final merged = mergeConcepts([_m('n1', 'Trees'), _m('n2', 'Tree'), _m('n3', 'Species'), _m('n4', 'Funktionen'), _m('n5', 'Funktion')]).concepts;
    expect(_shape(merged), [('funktion', 'Funktion', 2), ('species', 'Species', 1), ('tree', 'Tree', 2)]);
  });

  test('accents and hyphens do not tell two names apart', () {
    final merged = mergeConcepts([_m('n1', 'Schrödinger equation'), _m('n2', 'Schrodinger-Equation')]).concepts;
    expect(merged.single.key, 'schrodinger equation');
  });

  test('an abbreviation on its own joins the one concept it was written beside', () {
    final merged = mergeConcepts([_m('n1', 'Binary search tree (BST)'), _m('n2', 'BST')]).concepts;
    expect(merged.single.name, 'Binary search tree');
    expect(merged.single.aliases, ['BST']);
    expect(merged.single.mentions, hasLength(2));
  });

  test('an abbreviation that two concepts share stays on its own', () {
    final merged = mergeConcepts([_m('n1', 'Binary search tree (BST)'), _m('n2', 'Basic sorting table (BST)'), _m('n3', 'BST')]).concepts;
    expect(merged.map((c) => c.key), ['basic sorting table', 'binary search tree', 'bst']);
  });

  test('one name with two far definitions is two concepts, the same however the mentions come', () {
    final mentions = [
      _m('n1', 'Kernel', definition: 'The core of an operating system.', angle: 0),
      _m('n2', 'Kernel', definition: 'The vectors a linear map sends to zero.', angle: 90),
      _m('n3', 'Kernel', definition: 'The central program of an operating system.', angle: 10),
      _m('n4', 'kernel'),
      _m('n5', 'Heap'),
    ];
    final merged = mergeConcepts(mentions);
    expect(merged.concepts.map((c) => c.mentions.length), unorderedEquals([1, 3, 1]));
    final kernels = [for (final c in merged.concepts) if (c.norm == 'kernel') c];
    expect(kernels.map((c) => c.key).toSet(), hasLength(2));
    expect(kernels.every((c) => c.scope.isNotEmpty), isTrue);
    expect(merged.questions, isEmpty);
    for (var seed = 0; seed < 5; seed++) {
      final shuffled = [...mentions]..shuffle(math.Random(seed));
      expect(_shape(mergeConcepts(shuffled).concepts), _shape(merged.concepts));
    }
  });

  test('a definition is compared with the first of its group, so that a chain cannot pull two things together', () {
    final merged = mergeConcepts([
      _m('n1', 'Kernel', definition: 'a', angle: 0),
      _m('n2', 'Kernel', definition: 'b', angle: 50),
      _m('n3', 'Kernel', definition: 'c', angle: 100),
    ]).concepts;
    expect(merged.map((c) => c.mentions.length), unorderedEquals([2, 1]));
  });

  test('close concepts are asked about; a kept yes merges them and a kept no never does', () {
    final mentions = [_m('n1', 'Car', definition: 'A vehicle.', angle: 0), _m('n2', 'Automobile', definition: 'A road vehicle.', angle: 10)];
    final asked = mergeConcepts(mentions);
    expect(asked.concepts, hasLength(2));
    expect(asked.questions, hasLength(1));
    final yes = mergeConcepts(mentions, answers: [ConceptAnswer('car', '', 'automobile', '', true)]);
    expect(yes.concepts.single.mentions, hasLength(2));
    expect(yes.concepts.single.norms, {'car', 'automobile'});
    expect(yes.questions, isEmpty);
    final no = mergeConcepts(mentions, answers: [ConceptAnswer('car', '', 'automobile', '', false)]);
    expect(no.concepts, hasLength(2));
    expect(no.questions, isEmpty);
  });

  test('a yes about something that joined another concept does not chain on', () {
    final mentions = [_m('n1', 'Alpha', angle: 0), _m('n2', 'Beta', angle: 30), _m('n3', 'Gamma', angle: 60)];
    expect(mergeConcepts(mentions).questions, hasLength(2));
    final merged = mergeConcepts(mentions, answers: [ConceptAnswer('alpha', '', 'beta', '', true), ConceptAnswer('beta', '', 'gamma', '', true)]);
    expect(merged.concepts.map((c) => c.key), ['alpha', 'gamma']);
    expect(merged.questions, isEmpty); // (alpha and gamma are not close)
  });

  test('a name inside another is asked about only when the vectors are close', () {
    final close = mergeConcepts([_m('n1', 'Search tree', angle: 0), _m('n2', 'Binary search tree', angle: 45)]);
    expect(close.questions, hasLength(1));
    final far = mergeConcepts([_m('n1', 'Search tree', angle: 0), _m('n2', 'Binary search tree', angle: 80)]);
    expect(far.questions, isEmpty);
  });

  test('the pairs are asked about in one numbered request, and only what is answered is kept', () {
    final pairs = mergeConcepts([
      _m('n1', 'Car', definition: 'A vehicle.', angle: 0),
      _m('n2', 'Automobile', angle: 5),
      _m('n3', 'Sun', definition: 'A star.', angle: 90),
      _m('n4', 'Sol', definition: 'The star of our system.', angle: 95),
    ]).questions;
    expect(pairs, hasLength(2));
    final prompt = conceptQuestionsPrompt(pairs);
    expect(prompt.user, allOf(contains('1.\nA) '), contains('2.\nA) '), contains('A vehicle.'), contains('"Automobile"')));
    expect(prompt.system, contains('number | yes'));
    final answers = parseConceptAnswers('Here:\n**1** | Yes\n7 | yes\nnonsense', pairs);
    expect(answers.single.same, isTrue);
    expect({answers.single.nameA, answers.single.nameB}, {pairs.first.a.norm, pairs.first.b.norm});
    expect(parseConceptAnswers('1. 1 | no\n2) no.', pairs).map((a) => a.same), [false, false]);
  });
}
