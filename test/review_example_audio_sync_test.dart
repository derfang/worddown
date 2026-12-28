import 'package:flutter_test/flutter_test.dart';
import 'package:word_down/models/word.dart';
import 'package:word_down/services/database_service.dart';
import 'package:word_down/services/review_question_service.dart';

void main() {
  DictWord makeWord() => DictWord(id: 1, text: 'poke', meaning: 'to push');

  WordData makeWordData() => WordData(
        wordId: 1,
        senses: [
          WordSense(id: 's1', de: 'def 1', ex: 'First example sentence.', ty: 'verb'),
          WordSense(id: 's2', de: 'def 2', ex: 'Second example sentence.', ty: 'verb'),
        ],
        quotes: const [],
        videos: const [],
        comparisons: const [],
        usage: '',
        wisdom: const [],
        facts: const [],
        collocations: const [],
        misspellings: '',
        phrases: const [],
        compounds: const [],
      );

  group('PreparedReviewQuestion.matchesExampleAudio', () {
    test('returns true only when displayed text matches synthesized audio text', () {
      final prepared = PreparedReviewQuestion(
        word: makeWord(),
        wordData: makeWordData(),
        variants: const [],
        displayImageUrl: null,
        exampleAudioText: 'First example sentence.',
        exampleText: 'First example sentence.',
      );

      expect(prepared.matchesExampleAudio('First example sentence.'), isTrue);
      expect(prepared.matchesExampleAudio('  First example sentence.  '), isTrue);
      expect(prepared.matchesExampleAudio('Second example sentence.'), isFalse);
      expect(prepared.matchesExampleAudio(''), isFalse);
    });

    test('returns false when exampleAudioText is null', () {
      final prepared = PreparedReviewQuestion(
        word: makeWord(),
        wordData: makeWordData(),
        variants: const [],
        displayImageUrl: null,
        exampleAudioText: null,
      );

      expect(prepared.matchesExampleAudio('First example sentence.'), isFalse);
    });
  });

  group('ReviewQuestionService.resolveExampleText', () {
    test('prefers the generated example variant questionData', () {
      final variants = [
        QuestionTypeVariant(
          type: 'meaning',
          options: const [],
          questionData: null,
        ),
        QuestionTypeVariant(
          type: 'example',
          options: const [],
          questionData: '  Second example sentence.  ',
        ),
      ];

      final resolved = ReviewQuestionService.resolveExampleText(
        variants,
        makeWordData(),
      );
      expect(resolved, 'Second example sentence.');
    });

    test('falls back to a non-empty sense example when no example variant exists', () {
      final variants = [
        QuestionTypeVariant(
          type: 'meaning',
          options: const [],
          questionData: null,
        ),
      ];

      final resolved = ReviewQuestionService.resolveExampleText(
        variants,
        makeWordData(),
      );
      expect(
        ['First example sentence.', 'Second example sentence.'],
        contains(resolved),
      );
    });
  });
}
