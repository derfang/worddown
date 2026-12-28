import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'progress_service.dart';
import 'settings_service.dart';
import 'database_service.dart';
import 'wordup_api.dart';
import 'media_cache_service.dart';
import '../models/word.dart';
import '../utils/blank_masker.dart';

class ReviewOption {
  final int id;
  final String text;
  final bool isCorrect;
  ReviewOption(this.id, this.text, this.isCorrect);
}

class QuestionTypeVariant {
  final String type;
  final List<ReviewOption> options;
  final dynamic questionData;

  QuestionTypeVariant({
    required this.type,
    required this.options,
    required this.questionData,
  });
}

class PreparedReviewQuestion {
  final DictWord word;
  final WordData? wordData;
  final List<QuestionTypeVariant> variants;
  int currentVariantIndex;
  final String? displayImageUrl;
  final String? wordAudioPath;
  String? exampleAudioPath;
  Future<String?>? exampleAudioFuture;
  String? exampleAudioText;
  final String? exampleText;

  PreparedReviewQuestion({
    required this.word,
    required this.wordData,
    required this.variants,
    this.currentVariantIndex = 0,
    required this.displayImageUrl,
    this.wordAudioPath,
    this.exampleAudioPath,
    this.exampleAudioFuture,
    this.exampleAudioText,
    this.exampleText,
  });

  QuestionTypeVariant get currentVariant => variants[currentVariantIndex];

  /// Returns true if the preloaded example audio matches [displayedExample].
  bool matchesExampleAudio(String displayedExample) {
    final target = displayedExample.trim();
    return target.isNotEmpty &&
        exampleAudioText != null &&
        exampleAudioText!.trim() == target;
  }

  /// Starts synthesizing `'For example, [text]'` in the background if not
  /// already cached or in flight for that exact sentence.
  void prefetchExampleAudio(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    if (matchesExampleAudio(trimmed) &&
        (exampleAudioPath != null || exampleAudioFuture != null)) {
      return;
    }
    exampleAudioText = trimmed;
    exampleAudioPath = null;
    final sentenceText = 'For example, $trimmed';
    exampleAudioFuture = () async {
      try {
        final path = await WordupApi.getSentenceAudioPath(
          sentenceText,
          isUk: false,
        );
        if (exampleAudioText == trimmed) {
          exampleAudioPath = path;
        }
        return path;
      } catch (_) {
        return null;
      }
    }();
  }
}

class ReviewQuestionService {
  static final ReviewQuestionService _instance =
      ReviewQuestionService._internal();
  factory ReviewQuestionService() => _instance;
  ReviewQuestionService._internal();

  List<WordProgress> _currentSessionQueue = [];
  final Map<int, Future<PreparedReviewQuestion?>> _preparedQuestions = {};
  final Map<int, PreparedReviewQuestion> _completedQuestions = {};
  bool _isSessionActive = false;

  bool get isSessionActive => _isSessionActive;
  List<WordProgress> get currentSessionQueue => _currentSessionQueue;

  PreparedReviewQuestion? getCachedQuestion(int index) =>
      _completedQuestions[index];

  /// Starts an active review session and locks the queue so background events
  /// (such as Firestore sync or progress updates) cannot mutate or shrink it.
  void startReviewSession({BuildContext? context}) {
    _isSessionActive = false;
    prepareReviewSession(context: context, force: true);
    _isSessionActive = true;
  }

  /// Ends the active review session and cleans up temporary audio files and cached questions.
  void endReviewSession() {
    _isSessionActive = false;
    for (final q in _completedQuestions.values) {
      if (q.exampleAudioPath != null) {
        _deleteAudioFile(q.exampleAudioPath);
      } else if (q.exampleAudioFuture != null) {
        q.exampleAudioFuture!.then((path) {
          if (path != null) _deleteAudioFile(path);
        }).catchError((_) => null);
      }
    }
    _currentSessionQueue.clear();
    _preparedQuestions.clear();
    _completedQuestions.clear();
  }

  /// Starts or maintains a deterministic review queue and pre-makes questions
  void prepareReviewSession({BuildContext? context, bool force = false}) {
    if (_isSessionActive && !force) return;

    final progress = ProgressService();
    final due = progress.dueWords;
    if (due.isEmpty) {
      _currentSessionQueue.clear();
      _preparedQuestions.clear();
      _completedQuestions.clear();
      return;
    }

    // Check if the current queue is still valid (matches the due count/ids)
    final dueIds = due.map((e) => e.wordId).toSet();
    final currentIds = _currentSessionQueue.map((e) => e.wordId).toSet();

    if (_currentSessionQueue.isEmpty ||
        dueIds.difference(currentIds).isNotEmpty ||
        currentIds.difference(dueIds).isNotEmpty) {
      // Re-initialize queue with a single shuffle
      _currentSessionQueue = List<WordProgress>.from(due)..shuffle();
      _preparedQuestions.clear();
      _completedQuestions.clear();
    }

    // Prioritize question 0 first, then lazily warm up the 3 upcoming questions
    if (_currentSessionQueue.isNotEmpty) {
      getOrPrepareQuestion(0, context: context).then((_) {
        for (int i = 1; i <= 3 && i < _currentSessionQueue.length; i++) {
          getOrPrepareQuestion(i, context: context);
        }
      });
    }
  }

  Future<PreparedReviewQuestion?> getOrPrepareQuestion(
    int index, {
    BuildContext? context,
  }) {
    if (index >= _currentSessionQueue.length) return Future.value(null);
    if (_completedQuestions.containsKey(index))
      return Future.value(_completedQuestions[index]);
    return _preparedQuestions.putIfAbsent(
      index,
      () => _buildPreparedQuestion(index, _currentSessionQueue[index].wordId, context: context),
    );
  }

  Future<PreparedReviewQuestion?> getOrPrepareQuestionForWord(
    int wordId, {
    BuildContext? context,
  }) {
    if (_completedQuestionsByWord.containsKey(wordId))
      return Future.value(_completedQuestionsByWord[wordId]);
    return _preparedQuestionsByWord.putIfAbsent(
      wordId,
      () => _buildPreparedQuestion(null, wordId, context: context),
    );
  }

  final Map<int, Future<PreparedReviewQuestion?>> _preparedQuestionsByWord = {};
  final Map<int, PreparedReviewQuestion> _completedQuestionsByWord = {};

  void deleteExampleAudio(int index) {
    final q = _completedQuestions[index];
    if (q != null) {
      if (q.exampleAudioPath != null) {
        _deleteAudioFile(q.exampleAudioPath);
      } else if (q.exampleAudioFuture != null) {
        q.exampleAudioFuture!.then((path) {
          if (path != null) _deleteAudioFile(path);
        }).catchError((_) => null);
      }
    }
  }

  void deleteExampleAudioForWord(int wordId) {
    final q = _completedQuestionsByWord[wordId];
    if (q != null) {
      if (q.exampleAudioPath != null) {
        _deleteAudioFile(q.exampleAudioPath);
      } else if (q.exampleAudioFuture != null) {
        q.exampleAudioFuture!.then((path) {
          if (path != null) _deleteAudioFile(path);
        }).catchError((_) => null);
      }
    }
  }

  void _deleteAudioFile(String? path) {
    if (kIsWeb ||
        path == null ||
        path.isEmpty ||
        path.startsWith('http') ||
        path.startsWith('data:'))
      return;
    try {
      final file = File(path);
      if (file.existsSync()) {
        file.delete().catchError((_) => file);
      }
    } catch (_) {}
  }

  void resetSession() {
    for (final q in _completedQuestions.values) {
      _deleteAudioFile(q.exampleAudioPath);
    }
    for (final q in _completedQuestionsByWord.values) {
      _deleteAudioFile(q.exampleAudioPath);
    }
    _currentSessionQueue.clear();
    _preparedQuestions.clear();
    _completedQuestions.clear();
    _preparedQuestionsByWord.clear();
    _completedQuestionsByWord.clear();
  }

  List<DictWord> getRelevantDistractors(
    int count, {
    required int excludeId,
    Set<String>? excludeWords,
  }) {
    final progress = ProgressService();
    final Set<int> candidateIds = {};

    for (var lp in progress.learningWords) {
      if (lp.wordId != excludeId) candidateIds.add(lp.wordId);
    }
    for (var qId in progress.queuedWordsToLearn) {
      if (qId != excludeId) candidateIds.add(qId);
    }

    final lowerExcludeWords =
        excludeWords?.map((e) => e.trim().toLowerCase()).toSet() ?? {};
    lowerExcludeWords.addAll({'none', 'null', 'n/a', 'na'});

    final List<DictWord> pool = [];
    for (var id in candidateIds) {
      final w = DatabaseService.getWordById(id);
      if (w != null &&
          !lowerExcludeWords.contains(w.text.trim().toLowerCase())) {
        pool.add(w);
      }
    }

    pool.shuffle();
    final List<DictWord> results = pool.take(count).toList();

    if (results.length < count) {
      final existingIds = results.map((w) => w.id).toSet()..add(excludeId);
      final randomTop = DatabaseService.getRandomWords(
        count - results.length + 15,
      );
      for (var rw in randomTop) {
        if (!existingIds.contains(rw.id) &&
            !lowerExcludeWords.contains(rw.text.trim().toLowerCase())) {
          results.add(rw);
          existingIds.add(rw.id);
          if (results.length >= count) break;
        }
      }
    }

    return results;
  }

  Future<PreparedReviewQuestion?> _buildPreparedQuestion(
    int? index,
    int wordId, {
    BuildContext? context,
  }) async {
    final word = DatabaseService.getWordById(wordId);
    if (word == null) return null;

    // 1. Fetch / resolve WordData JSON
    WordData? wordData;
    try {
      final json = await WordupApi.fetchWordData(
        word.id.toString(),
        wordText: word.text,
        isPrefetch: true,
      );
      if (json.isNotEmpty) {
        wordData = WordData.fromJson(word.id, json);
      }
    } catch (_) {}

    // If cloud data could not be fetched or has no senses, skip this word from review
    if (wordData == null || wordData.senses.isEmpty) {
      print(
        '⚠️ [ReviewQuestionService] Word ${word.id} ("${word.text}") has no rich definitions/senses. Skipping.',
      );
      return null;
    }

    // 2. Pre-cache word illustration into RAM + disk
    String? displayImageUrl;
    if (wordData != null) {
      List<String> availableImages = [];
      if (wordData.imageUrl != null && wordData.imageUrl!.isNotEmpty) {
        availableImages.add(wordData.imageUrl!);
      }
      for (var sense in wordData.senses) {
        if (sense.imageUrl != null && sense.imageUrl!.isNotEmpty)
          availableImages.add(sense.imageUrl!);
        for (var tip in sense.tips) {
          if (tip.imageUrl != null && tip.imageUrl!.isNotEmpty)
            availableImages.add(tip.imageUrl!);
        }
      }
      availableImages = availableImages.toSet().toList();

      if (availableImages.isNotEmpty) {
        final preferredUrl = ProgressService().getPreferredImage(word.id);
        displayImageUrl =
            (preferredUrl != null && availableImages.contains(preferredUrl))
            ? preferredUrl
            : availableImages.first;

        try {
          final cachedFile = await MediaCacheService.ensureMediaCached(
            word.id,
            displayImageUrl,
          );
          ImageProvider provider;
          if (cachedFile != null && cachedFile.existsSync()) {
            provider = FileImage(cachedFile);
          } else {
            provider = NetworkImage(displayImageUrl);
          }
          final stream = provider.resolve(ImageConfiguration.empty);
          stream.addListener(
            ImageStreamListener((_, _) {}, onError: (_, _) {}),
          );
          if (context != null && context.mounted) {
            await precacheImage(provider, context).catchError((_) {});
          }
        } catch (_) {}
      }
    }

    // 3. Pre-fetch and await pronunciation audio + sentence audio
    String? wordAudioPath;
    try {
      wordAudioPath = await WordupApi.getAudioPath(
        word.id.toString(),
        wordText: word.text,
        isUk: false,
        useGoogleTts: false,
      );
    } catch (_) {}

    // 4. Pre-make ALL available question type variants for instant shuffle
    final settings = SettingsService();
    List<String> types = [];
    if (settings.enableMeaningQuestion) types.add('meaning');
    if (settings.enableQuoteQuestion && wordData.quotes.isNotEmpty)
      types.add('quote');
    if (settings.enableSynonymQuestion &&
        wordData.senses.any((s) => s.sy.isNotEmpty))
      types.add('synonym');
    if (settings.enableAntonymQuestion &&
        wordData.senses.any((s) => s.op.isNotEmpty))
      types.add('antonym');
    if (settings.enableExampleQuestion &&
        wordData.senses.any((s) => s.ex.isNotEmpty))
      types.add('example');
    if (settings.enableMisspellingQuestion && wordData.misspellings.isNotEmpty)
      types.add('misspelling');
    if (settings.enableSpellingQuestion) types.add('listening');
    if (settings.enableCompareQuestion && wordData.comparisons.isNotEmpty)
      types.add('compare');

    if (types.isEmpty) types.add('meaning');
    types.shuffle();

    final List<QuestionTypeVariant> variants = [];
    for (var type in types) {
      final v = await _generateVariant(type, word, wordData);
      if (v != null) variants.add(v);
    }
    if (variants.isEmpty) {
      final fallback = await _generateVariant('meaning', word, wordData);
      if (fallback != null) variants.add(fallback);
    }
    if (variants.isEmpty) {
      return null;
    }

    // Derive exampleText from the generated 'example' variant when available so
    // preloaded TTS audio always matches the sentence shown on the card.
    final String? exampleText = resolveExampleText(variants, wordData);

    final prepared = PreparedReviewQuestion(
      word: word,
      wordData: wordData,
      variants: variants,
      currentVariantIndex: 0,
      displayImageUrl: displayImageUrl,
      wordAudioPath: wordAudioPath,
      exampleAudioPath: null,
      exampleText: exampleText,
    );

    // Asynchronously kick off Edge TTS sentence audio synthesis without blocking question readiness
    if (exampleText != null && exampleText.isNotEmpty) {
      prepared.prefetchExampleAudio(exampleText);
    }

    if (index != null) {
      _completedQuestions[index] = prepared;
    }
    _completedQuestionsByWord[wordId] = prepared;
    return prepared;
  }

  /// Selects the canonical example sentence for a prepared question, preferring
  /// the generated `'example'` variant's sentence so UI text and preloaded TTS
  /// audio stay synchronized even if the user shuffles question types.
  @visibleForTesting
  static String? resolveExampleText(
    List<QuestionTypeVariant> variants,
    WordData? wordData,
  ) {
    for (final v in variants) {
      if (v.type == 'example' && v.questionData is String) {
        final qEx = (v.questionData as String).trim();
        if (qEx.isNotEmpty) return qEx;
      }
    }
    if (wordData != null) {
      final sensesWithEx = wordData.senses
          .where((s) => s.ex.trim().isNotEmpty)
          .toList();
      if (sensesWithEx.isNotEmpty) {
        sensesWithEx.shuffle();
        return sensesWithEx.first.ex.trim();
      }
    }
    return null;
  }

  Future<QuestionTypeVariant?> _generateVariant(
    String type,
    DictWord word,
    WordData? data,
  ) async {
    dynamic questionData;
    List<ReviewOption> options = [];
    final distractors = getRelevantDistractors(3, excludeId: word.id);

    if (type == 'meaning' || type == 'listening') {
      options.add(ReviewOption(word.id, word.meaning, true));
      for (var d in distractors) {
        options.add(ReviewOption(d.id, d.meaning, false));
      }
    } else if (type == 'quote' || type == 'example') {
      final isQuote = type == 'quote';
      if (isQuote) {
        if (data == null || data.quotes.isEmpty) return null;
        final validQuotes = data.quotes
            .where((q) =>
                q.text.trim().isNotEmpty &&
                BlankMasker.canMask(q.text, word.text))
            .toList();
        if (validQuotes.isEmpty) return null;
        validQuotes.shuffle();
        questionData = validQuotes.first;
      } else {
        if (data == null) return null;
        final sensesWithEx = data.senses
            .where((s) =>
                s.ex.trim().isNotEmpty &&
                BlankMasker.canMask(s.ex, word.text))
            .toList();
        if (sensesWithEx.isEmpty) return null;
        sensesWithEx.shuffle();
        final sense = sensesWithEx.first;
        questionData = sense.ex;
      }
      options.add(ReviewOption(word.id, word.text, true));
      for (var d in distractors) {
        options.add(ReviewOption(d.id, d.text, false));
      }
    } else if (type == 'synonym' || type == 'antonym') {
      final isSynonym = type == 'synonym';
      if (data == null ||
          !data.senses.any(
            (s) => isSynonym ? s.sy.isNotEmpty : s.op.isNotEmpty,
          ))
        return null;
      final sense = data.senses.firstWhere(
        (s) => isSynonym ? s.sy.isNotEmpty : s.op.isNotEmpty,
      );
      final rawList = isSynonym ? sense.sy : sense.op;
      final targetWords =
          rawList
              .split(',')
              .map((e) => e.trim())
              .where(
                (e) =>
                    e.isNotEmpty &&
                    e.toLowerCase() != 'none' &&
                    e.toLowerCase() != 'null' &&
                    e.toLowerCase() != 'n/a',
              )
              .toList()
            ..shuffle();
      if (targetWords.isEmpty) return null;
      final correctText = targetWords.take(3).join(', ');
      questionData = correctText;

      options.add(ReviewOption(word.id, correctText, true));

      final potentialDistractors = getRelevantDistractors(
        10,
        excludeId: word.id,
      );
      List<String> distractorTexts = [];
      await Future.wait(
        potentialDistractors.map((d) async {
          if (distractorTexts.length >= 3) return;
          try {
            final json = await WordupApi.fetchWordData(
              d.id.toString(),
              wordText: d.text,
              isPrefetch: true,
              persistToDisk: ProgressService().isActiveWord(d.id),
            );
            if (json.isNotEmpty) {
              final wd = WordData.fromJson(d.id, json);
              final dSense = wd.senses.firstWhere(
                (s) => isSynonym ? s.sy.isNotEmpty : s.op.isNotEmpty,
                orElse: () => WordSense(id: '', de: '', ex: '', ty: ''),
              );
              final dRawList = isSynonym ? dSense.sy : dSense.op;
              if (dRawList.isNotEmpty) {
                final dWords =
                    dRawList
                        .split(',')
                        .map((e) => e.trim())
                        .where(
                          (w) =>
                              w.isNotEmpty &&
                              w.toLowerCase() != 'none' &&
                              w.toLowerCase() != 'null' &&
                              w.toLowerCase() != 'n/a',
                        )
                        .toList()
                      ..shuffle();
                if (dWords.isNotEmpty) {
                  final text = dWords.take(3).join(', ');
                  if (!distractorTexts.contains(text) &&
                      text != correctText &&
                      distractorTexts.length < 3) {
                    distractorTexts.add(text);
                  }
                }
              }
            }
          } catch (_) {}
        }),
      );

      while (distractorTexts.length < 3) {
        final fakes = DatabaseService.getRandomWords(6, excludeId: word.id)
            .map((w) => w.text.trim())
            .where(
              (w) =>
                  w.isNotEmpty &&
                  w.toLowerCase() != 'none' &&
                  w.toLowerCase() != word.text.toLowerCase(),
            )
            .take(3)
            .toList();
        if (fakes.length == 3) {
          final text = fakes.join(', ');
          if (!distractorTexts.contains(text) && text != correctText) {
            distractorTexts.add(text);
          }
        }
      }

      for (var i = 0; i < 3; i++) {
        options.add(ReviewOption(distractors[i].id, distractorTexts[i], false));
      }
    } else if (type == 'compare') {
      if (data == null || data.comparisons.isEmpty) return null;

      // Only keep comparisons whose text actually contains a maskable form of the target word
      final validComps = data.comparisons
          .where((c) =>
              c.text.trim().isNotEmpty &&
              BlankMasker.canMask(c.text, word.text))
          .toList();
      if (validComps.isEmpty) return null;

      final comp = (validComps..shuffle()).first;
      questionData = comp;

      // Exclude ALL compared words from the options so options aren't confusingly similar
      final Set<String> excludeWords = data.comparisons
          .map((c) => c.word.trim().toLowerCase())
          .toSet();
      excludeWords.add(word.text.trim().toLowerCase());

      options.add(ReviewOption(word.id, word.text, true));
      final dist = getRelevantDistractors(
        3,
        excludeId: word.id,
        excludeWords: excludeWords,
      );
      for (var d in dist) {
        options.add(ReviewOption(d.id, d.text, false));
      }
    } else if (type == 'misspelling') {
      if (data == null || data.misspellings.isEmpty) return null;
      List<String> miss = data.misspellings
          .split(RegExp(r'[,|]'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      miss.shuffle();
      List<String> selectedMiss = miss.take(3).toList();
      while (selectedMiss.length < 3) {
        String fake = _generateFakeMisspelling(word.text, selectedMiss.length);
        if (!selectedMiss.contains(fake) && fake != word.text) {
          selectedMiss.add(fake);
        }
      }
      options.add(ReviewOption(word.id, word.text, true));
      for (int i = 0; i < selectedMiss.length; i++) {
        options.add(ReviewOption(-1, selectedMiss[i], false));
      }
    }

    options.shuffle();
    return QuestionTypeVariant(
      type: type,
      options: options,
      questionData: questionData,
    );
  }

  String _generateFakeMisspelling(String word, int seed) {
    if (word.length <= 3) return word + 'e';
    final chars = word.split('');
    final idx =
        1 +
        ((DateTime.now().millisecondsSinceEpoch + seed) % (chars.length - 2));
    final tmp = chars[idx];
    chars[idx] = chars[idx + 1];
    chars[idx + 1] = tmp;
    return chars.join('');
  }
}
