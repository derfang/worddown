import 'package:flutter_test/flutter_test.dart';
import 'package:word_down/utils/blank_masker.dart';

void main() {
  group('BlankMasker.cleanEntry', () {
    test('strips dictionary placeholders and parenthetical hints', () {
      expect(
        BlankMasker.cleanEntry('take a poke at somebody/something'),
        'take a poke at',
      );
      expect(BlankMasker.cleanEntry('take somebody/something in'), 'take in');
      expect(BlankMasker.cleanEntry("keep one's cool"), 'keep cool');
      expect(BlankMasker.cleanEntry('hurry (up)'), 'hurry');
      expect(BlankMasker.cleanEntry('help oneself (to something)'), 'help');
    });
  });

  group('BlankMasker.mask - Pass 1 (contiguous & inflections)', () {
    test('masks placeholder idiom matching user screenshot', () {
      final res = BlankMasker.mask(
        'Why not take a poke at learning a new language?',
        'take a poke at somebody/something',
      );
      expect(res.didMask, isTrue);
      expect(res.maskedText, 'Why not _______ learning a new language?');
    });

    test('masks regular inflections (e-drop, y-to-i, CVC doubling, -ic, -ie)', () {
      expect(
        BlankMasker.mask('Stop poking the bear!', 'poke').maskedText,
        'Stop _______ the bear!',
      );
      expect(
        BlankMasker.mask('She poked the fire.', 'poke').maskedText,
        'She _______ the fire.',
      );
      expect(
        BlankMasker.mask('He tried his best.', 'try').maskedText,
        'He _______ his best.',
      );
      expect(
        BlankMasker.mask('The bus stopped abruptly.', 'stop').maskedText,
        'The bus _______ abruptly.',
      );
      expect(
        BlankMasker.mask('Everyone panicked immediately.', 'panic').maskedText,
        'Everyone _______ immediately.',
      );
      expect(
        BlankMasker.mask('He is lying on the couch.', 'lie').maskedText,
        'He is _______ on the couch.',
      );
    });

    test('masks irregular verb forms', () {
      expect(
        BlankMasker.mask('She took a deep breath.', 'take').maskedText,
        'She _______ a deep breath.',
      );
      expect(
        BlankMasker.mask('We have taken the train.', 'take').maskedText,
        'We have _______ the train.',
      );
      expect(
        BlankMasker.mask('He gave me a book.', 'give').maskedText,
        'He _______ me a book.',
      );
      expect(
        BlankMasker.mask('They kept the secret.', 'keep').maskedText,
        'They _______ the secret.',
      );
      expect(
        BlankMasker.mask('She went home early.', 'go').maskedText,
        'She _______ home early.',
      );
    });

    test('masks slash alternatives and hyphenation variants', () {
      expect(
        BlankMasker.mask('The toast was completely burnt.', 'burnt/burned')
            .maskedText,
        'The toast was completely _______.',
      );
      expect(
        BlankMasker.mask('He is getting used to the cold.', 'be/get used to')
            .didMask,
        isTrue,
      );
      expect(
        BlankMasker.mask('She is a well known author.', 'well-known')
            .maskedText,
        'She is a _______ author.',
      );
    });
  });

  group('BlankMasker.mask - Pass 2 & 3 (separable phrasal verbs)', () {
    test('masks explicit internal placeholder gap preserving middle words', () {
      final res = BlankMasker.mask(
        'She took the stray dog in.',
        'take somebody/something in',
      );
      expect(res.didMask, isTrue);
      expect(res.maskedText, 'She _______ the stray dog _______.');

      final coolRes = BlankMasker.mask(
        'He kept his cool during the storm.',
        "keep one's cool",
      );
      expect(coolRes.didMask, isTrue);
      expect(coolRes.maskedText, 'He _______ his _______ during the storm.');
    });

    test('masks implicit separable phrasal verb preserving middle words', () {
      final res = BlankMasker.mask('She gave the bad habit up.', 'give up');
      expect(res.didMask, isTrue);
      expect(res.maskedText, 'She _______ the bad habit _______.');
    });
  });

  group('BlankMasker.mask - unmatchable sentences', () {
    test('returns didMask == false and leaves text unchanged', () {
      const sentence = 'The weather looks sunny today.';
      final res = BlankMasker.mask(sentence, 'ephemeral');
      expect(res.didMask, isFalse);
      expect(res.maskedText, sentence);
      expect(BlankMasker.canMask(sentence, 'ephemeral'), isFalse);
    });
  });
}
