import 'package:flutter_test/flutter_test.dart';
import 'package:word_down/services/translation_service.dart';

void main() {
  group('TranslationService.parseGoogleDictResponse', () {
    test('extracts primary translation and POS-grouped dictionary meanings', () {
      final sample = [
        [
          ['بهم زدن', 'poke', null, null, 1],
        ],
        [
          [
            'noun',
            ['فشار با نوک انگشت', 'سقلمه', 'حرکت'],
            [],
            'poke',
            1,
          ],
          [
            'verb',
            ['بهم زدن', 'سیخ زدن', 'هل دادن'],
            [],
            'poke',
            2,
          ],
        ],
      ];

      final parsed = TranslationService.parseGoogleDictResponse(sample);
      expect(parsed.primary, 'بهم زدن');
      expect(parsed.groups.length, 2);
      expect(parsed.groups[0].partOfSpeech, 'noun');
      expect(parsed.groups[0].meanings, ['فشار با نوک انگشت', 'سقلمه', 'حرکت']);
      expect(parsed.groups[1].partOfSpeech, 'verb');
      expect(parsed.groups[1].meanings, ['بهم زدن', 'سیخ زدن', 'هل دادن']);
    });
  });

  group('TranslationService.parseWiktionaryWikitext', () {
    test('scopes strictly to ==English== section and groups by POS', () {
      const sampleWikitext = '''
==English==
===Noun===
* Persian: {{t+|fa|تلنگر|tr=talangor}}, {{t|fa|سقلمه}}
===Verb===
* Persian: {{t|fa|سیخ زدن}}, {{t+|fa|[[هل دادن]]}}
* Mandarin: {{t+|cmn|戳|tr=chuō}}

==French==
===Noun===
* Persian: {{t|fa|نباید اضافه شود}}
''';

      final faGroups =
          TranslationService.parseWiktionaryWikitext(sampleWikitext, 'fa');
      expect(faGroups.length, 2);
      expect(faGroups[0].partOfSpeech, 'noun');
      expect(faGroups[0].meanings, ['تلنگر', 'سقلمه']);
      expect(faGroups[1].partOfSpeech, 'verb');
      expect(faGroups[1].meanings, ['سیخ زدن', 'هل دادن']);

      // Ensure ==French== entry was ignored
      final allFaTerms = faGroups.expand((g) => g.meanings).toList();
      expect(allFaTerms.contains('نباید اضافه شود'), isFalse);

      // Verify zh-CN maps to cmn/zh
      final zhGroups =
          TranslationService.parseWiktionaryWikitext(sampleWikitext, 'zh-CN');
      expect(zhGroups.length, 1);
      expect(zhGroups[0].meanings, ['戳']);
    });
  });

  group('TranslationService.parseMyMemoryResponse', () {
    test('filters low-confidence matches, echoes, and punctuation noise', () {
      final sample = {
        'matches': [
          {'translation': 'طعنه زدن به.', 'match': 0.92},
          {'translation': 'take a poke at', 'match': 1.0},
          {'translation': 'نوک بزن', 'match': 0.4},
          {'translation': '«دست انداختن»', 'match': 0.88},
        ],
      };

      final matches =
          TranslationService.parseMyMemoryResponse(sample, 'take a poke at');
      expect(matches.length, 2);
      expect(matches[0].text, 'طعنه زدن به');
      expect(matches[1].text, 'دست انداختن');
    });
  });

  group('TranslationService.mergeResults & serialization', () {
    test('deduplicates ZWNJ/spacing/punctuation variants and preserves POS', () {
      final merged = TranslationService.mergeResults(
        cleanedWord: 'ephemeral',
        wiktionaryGroups: const [
          TranslationGroup(partOfSpeech: 'adjective', meanings: ['زودگذر']),
        ],
        googleParsed: const GoogleDictParsed(
          primary: 'زود گذر.',
          groups: [
            TranslationGroup(
              partOfSpeech: 'adjective',
              meanings: ['زود گذر', 'بی دوام', 'یک روزه'],
            ),
          ],
        ),
        myMemoryMatches: const [
          MyMemoryMatch(text: 'بیدوام.', matchScore: 0.9),
        ],
      );

      expect(merged, isNotNull);
      expect(merged!.groups.length, 1);
      expect(merged.groups.first.meanings, ['زودگذر', 'بی دوام', 'یک روزه']);
      expect(merged.topMeanings, ['زودگذر', 'بی دوام', 'یک روزه']);
      expect(merged.source, contains('Wiktionary'));
      expect(merged.source, contains('Dictionary'));

      // JSON round-trip
      final roundTrip = WordTranslationResult.fromJson(merged.toJson());
      expect(roundTrip.primary, merged.primary);
      expect(roundTrip.topMeanings, merged.topMeanings);
      expect(roundTrip.groups.length, merged.groups.length);
      expect(roundTrip.source, merged.source);
    });

    test('promotes high-confidence MyMemory phrase translations for idioms', () {
      final merged = TranslationService.mergeResults(
        cleanedWord: 'take a poke at',
        wiktionaryGroups: const [],
        googleParsed: const GoogleDictParsed(
          primary: 'یک بهم زدن',
          groups: [],
        ),
        myMemoryMatches: const [
          MyMemoryMatch(text: 'طعنه زدن به', matchScore: 0.92),
        ],
      );

      expect(merged, isNotNull);
      expect(merged!.primary, 'طعنه زدن به');
      expect(merged.groups.first.partOfSpeech, 'phrase');
    });
  });
}
