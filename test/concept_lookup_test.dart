import 'package:flutter_test/flutter_test.dart';
import 'package:notes/graph/concept_lookup.dart';
import 'package:notes/graph/concept_model.dart';
import 'package:notes/graph/concept_rank.dart';
import 'package:notes/graph/connecting_question.dart';

void main() {
  final names = ['Heapsort', 'Heap', 'Binary tree', 'Énergie cinétique', 'OS', 'Time', 'Vitesse'];
  final data = ConceptData([for (final n in names) IndexedConcept(name: n, aliases: n == 'OS' ? const ['Operating system'] : const [])], const [
    ConceptEdge(0, ConceptRelation.requires, 1, []),
    ConceptEdge(1, ConceptRelation.isA, 2, []),
    ConceptEdge(0, ConceptRelation.relatedTo, 2, []),
    ConceptEdge(1, ConceptRelation.partOf, 4, []),
  ]);

  test('a concept is found by any of its names, and a near one by its letters', () {
    expect(data.lookup('binary trees'), [2]);
    expect(data.lookup('Operating System (OS)'), [4]);
    expect(data.lookup('Quicksort'), isEmpty);
    expect(data.near('heapsrt'), ['Heapsort', 'Heap']);
  });

  test('the shortest chains, relations walked either way; none is none', () {
    expect(data.chains([0], [2]), [[2]]);
    expect(data.chains([0], [4]), [[0, 3]]);
    expect(data.chains([0], [5]), isEmpty);
  });

  test('the concepts a question names', () {
    expect(data.named("Quel est le lien entre l'énergie cinétique et la vitesse ?"), [[3], [6]]);
    expect(data.named('How is heapsort related to a binary tree?'), [[0], [2]]);
    expect(data.named('What is the os of my laptop'), isEmpty);
    expect(data.named('how does the OS work'), [[4]]);
  });

  test('the rank stays near its seeds, is shared out whole and is the same every time', () {
    final graph = ConceptRankGraph(4, const [(0, 1, 1), (1, 2, 1), (2, 3, 1)]);
    final at = graph.rank([0]);
    expect(at.fold<double>(0, (s, x) => s + x), closeTo(1, 1e-9));
    expect(at[0], greaterThan(at[2]));
    expect(at[1], greaterThan(at[2]));
    expect(at[2], greaterThan(at[3]));
    expect(graph.rank([0]), at);
  });

  test('a question about connections is one, in the five languages', () {
    for (final q in [
      'How is heapsort related to a heap?', 'Why are X and Y related?', 'Compare mitosis and meiosis', 'What is the difference between TCP and UDP?', 'What do I need to know before eigenvalues?',
      'Wie hängt Heapsort mit dem Heap zusammen?', 'Was ist der Unterschied zwischen TCP und UDP?', 'Vergleiche Mitose und Meiose', 'Was muss ich wissen, bevor ich das lerne?',
      "Quel est le lien entre l'ADN et l'ARN ?", 'Comment la photosynthèse est-elle liée à la respiration ?', 'Comparez la mitose et la méiose', 'Que faut-il savoir avant les intégrales ?',
      '¿Cuál es la diferencia entre TCP y UDP?', '¿Cómo se relaciona el ADN con las proteínas?', '¿Qué necesito saber antes de las integrales?',
      'Che relazione c’è tra DNA e RNA?', 'Come sono collegati il cuore e i polmoni?', 'Confronta mitosi e meiosi', 'Cosa devo sapere prima degli integrali?',
    ]) {
      expect(asksHowConnected(q), isTrue, reason: q);
    }
  });

  test('any other question is not', () {
    for (final q in [
      'What is a heap?', 'How does photosynthesis work?', 'When is the exam?', 'Summarise my notes on mitosis', 'Why is the sky blue?', 'How do I add two numbers and then compare?',
      'Where did I write about links?', 'Was ist Mitose?', 'Wie funktioniert die Photosynthese?', "Qu'est-ce qu'un tas ?", 'Comment fonctionne un moteur ?', '¿Qué es un montón?',
      '¿Cómo funciona el corazón?', "Cos'è la mitosi?", 'Come funziona un motore?', 'What is the legal basis of contracts?',
    ]) {
      expect(asksHowConnected(q), isFalse, reason: q);
    }
  });
}
