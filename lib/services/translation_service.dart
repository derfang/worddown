import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/blank_masker.dart';
import 'settings_service.dart';

class TranslationGroup {
  final String partOfSpeech;
  final List<String> meanings;

  const TranslationGroup({
    required this.partOfSpeech,
    required this.meanings,
  });

  Map<String, dynamic> toJson() => {
        'pos': partOfSpeech,
        'meanings': meanings,
      };

  factory TranslationGroup.fromJson(Map<String, dynamic> json) {
    final raw = json['meanings'];
    final meanings = raw is List
        ? raw.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
        : <String>[];
    return TranslationGroup(
      partOfSpeech: json['pos']?.toString() ?? '',
      meanings: meanings,
    );
  }
}

class WordTranslationResult {
  final String primary;
  final List<String> topMeanings;
  final List<TranslationGroup> groups;
  final String source;

  const WordTranslationResult({
    required this.primary,
    required this.topMeanings,
    required this.groups,
    required this.source,
  });

  bool get hasExpandableDetails {
    if (groups.length > 1) return true;
    if (groups.length == 1 && groups.first.meanings.length > topMeanings.length) {
      return true;
    }
    return groups.any(
      (g) =>
          g.partOfSpeech.isNotEmpty &&
          g.partOfSpeech.toLowerCase() != 'translation',
    );
  }

  Map<String, dynamic> toJson() => {
        'primary': primary,
        'topMeanings': topMeanings,
        'groups': groups.map((g) => g.toJson()).toList(),
        'source': source,
      };

  factory WordTranslationResult.fromJson(Map<String, dynamic> json) {
    final rawTop = json['topMeanings'];
    final top = rawTop is List
        ? rawTop
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList()
        : <String>[];
    final rawGroups = json['groups'];
    final groups = rawGroups is List
        ? rawGroups
            .whereType<Map>()
            .map((g) => TranslationGroup.fromJson(Map<String, dynamic>.from(g)))
            .where((g) => g.meanings.isNotEmpty)
            .toList()
        : <TranslationGroup>[];
    final primary = json['primary']?.toString().trim() ??
        (top.isNotEmpty ? top.first : '');
    return WordTranslationResult(
      primary: primary,
      topMeanings: top.isNotEmpty ? top : (primary.isNotEmpty ? [primary] : []),
      groups: groups,
      source: json['source']?.toString() ?? '',
    );
  }
}

class GoogleDictParsed {
  final String? primary;
  final List<TranslationGroup> groups;

  const GoogleDictParsed({this.primary, required this.groups});
}

class MyMemoryMatch {
  final String text;
  final double matchScore;

  const MyMemoryMatch({required this.text, required this.matchScore});
}

class TranslationService {
  static final TranslationService _instance = TranslationService._internal();
  factory TranslationService() => _instance;
  TranslationService._internal();

  static const String _cachePrefix = 'tr_v2_';
  static const String _userAgent =
      'WordDownApp/1.3 (https://github.com/derfang/worddown)';

  final Map<String, WordTranslationResult> _richMemoryCache = {};
  SharedPreferences? _prefs;

  Future<void> _ensurePrefs() async {
    _prefs ??= await SharedPreferences.getInstance();
  }

  /// Normalizes a translation string for deduplication so minor spacing,
  /// Persian ZWNJ (\u200c), or trailing punctuation variants collapse together.
  @visibleForTesting
  static String normalizeForDedup(String value) {
    return value
        .toLowerCase()
        .replaceAll('\u200c', '')
        .replaceAll('\u200f', '')
        .replaceAll('\u200e', '')
        .replaceAll(RegExp(r'[\s\.,!؟،؛:«»"\x27\(\)\[\]—\-]+'), '')
        .trim();
  }

  /// Cleans stray quotation marks, guillemets, and trailing punctuation.
  static String _cleanDisplayTerm(String raw) {
    return raw
        .replaceAll(RegExp(r'^[«»"\x27\s\.,!؟،؛:]+|[«»"\x27\s\.,!؟،؛:]+$'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Parses a Google Translate `dt=t&dt=bd` JSON payload.
  @visibleForTesting
  static GoogleDictParsed parseGoogleDictResponse(dynamic data) {
    String? primary;
    final List<TranslationGroup> groups = [];

    if (data is List) {
      if (data.isNotEmpty && data[0] is List && (data[0] as List).isNotEmpty) {
        final firstSentence = data[0][0];
        if (firstSentence is List && firstSentence.isNotEmpty) {
          final cleaned = _cleanDisplayTerm(firstSentence[0]?.toString() ?? '');
          if (cleaned.isNotEmpty) primary = cleaned;
        }
      }

      if (data.length > 1 && data[1] is List) {
        for (final block in (data[1] as List)) {
          if (block is! List || block.length < 2) continue;
          final pos = block[0]?.toString().trim().toLowerCase() ?? '';
          final rawTerms = block[1];
          if (rawTerms is! List) continue;
          final meanings = <String>[];
          final seen = <String>{};
          for (final t in rawTerms) {
            final term = _cleanDisplayTerm(t?.toString() ?? '');
            if (term.isEmpty) continue;
            final key = normalizeForDedup(term);
            if (key.isEmpty || seen.contains(key)) continue;
            seen.add(key);
            meanings.add(term);
            if (meanings.length >= 6) break;
          }
          if (meanings.isNotEmpty) {
            groups.add(TranslationGroup(partOfSpeech: pos, meanings: meanings));
          }
        }
      }
    }

    return GoogleDictParsed(primary: primary, groups: groups);
  }

  static Set<String> _wiktionaryLangCodes(String targetLang) {
    final normalized = targetLang.trim().toLowerCase();
    if (normalized == 'zh-cn' || normalized == 'zh-tw' || normalized == 'zh') {
      return {'cmn', 'zh', 'yue'};
    }
    return {normalized.split('-').first};
  }

  static String? _normalizePosHeading(String heading) {
    final lower = heading.trim().toLowerCase();
    if (lower.startsWith('noun')) return 'noun';
    if (lower.startsWith('verb')) return 'verb';
    if (lower.startsWith('adjective')) return 'adjective';
    if (lower.startsWith('adverb')) return 'adverb';
    if (lower.startsWith('interjection')) return 'interjection';
    if (lower.startsWith('preposition')) return 'preposition';
    if (lower.startsWith('conjunction')) return 'conjunction';
    if (lower.startsWith('pronoun')) return 'pronoun';
    if (lower.startsWith('idiom')) return 'idiom';
    if (lower.startsWith('phrase')) return 'phrase';
    return null;
  }

  static String _stripWikiMarkup(String raw) {
    var s = raw.trim();
    // Convert [[target|display]] -> display, [[target]] -> target
    s = s.replaceAllMapped(RegExp(r'\[\[([^\]|]+)\|([^\]]+)\]\]'), (m) => m.group(2)!);
    s = s.replaceAllMapped(RegExp(r'\[\[([^\]]+)\]\]'), (m) => m.group(1)!);
    // Remove wiki quotes
    s = s.replaceAll("'''", '').replaceAll("''", '');
    return _cleanDisplayTerm(s);
  }

  /// Parses English Wiktionary wikitext, scoped strictly to the `==English==`
  /// section, extracting `{{t|lang|term}}` and `{{t+|lang|term}}` entries
  /// grouped by their nearest part-of-speech heading.
  @visibleForTesting
  static List<TranslationGroup> parseWiktionaryWikitext(
    String wikitext,
    String targetLang,
  ) {
    if (wikitext.trim().isEmpty) return [];

    // Isolate ==English== section so other languages on the page are ignored.
    final englishHeader = RegExp(r'^==\s*English\s*==\s*$', multiLine: true);
    final englishMatch = englishHeader.firstMatch(wikitext);
    if (englishMatch == null) return [];

    final afterEnglish = wikitext.substring(englishMatch.end);
    final nextLangHeader = RegExp(r'^==[^=].*?==\s*$', multiLine: true);
    final nextLangMatch = nextLangHeader.firstMatch(afterEnglish);
    final englishSection = nextLangMatch != null
        ? afterEnglish.substring(0, nextLangMatch.start)
        : afterEnglish;

    final langCodes = _wiktionaryLangCodes(targetLang);
    final templateRegex = RegExp(r'\{\{\s*t(?:\+|check)?\s*\|\s*([a-zA-Z\-]+)\s*\|\s*([^|}]+)');
    final headingRegex = RegExp(r'^===+\s*([^=]+?)\s*===+\s*$');

    String currentPos = '';
    final Map<String, List<String>> posMap = {};
    final Map<String, Set<String>> posSeen = {};

    for (final line in englishSection.split('\n')) {
      final headingMatch = headingRegex.firstMatch(line);
      if (headingMatch != null) {
        final maybePos = _normalizePosHeading(headingMatch.group(1) ?? '');
        if (maybePos != null) {
          currentPos = maybePos;
        }
        continue;
      }

      for (final match in templateRegex.allMatches(line)) {
        final code = (match.group(1) ?? '').trim().toLowerCase();
        if (!langCodes.contains(code)) continue;

        final rawTerm = match.group(2) ?? '';
        // Skip named template arguments like tr=..., alt=..., etc.
        if (rawTerm.contains('=')) continue;
        final cleaned = _stripWikiMarkup(rawTerm);
        if (cleaned.isEmpty) continue;

        final pos = currentPos.isNotEmpty ? currentPos : 'translation';
        final dedupKey = normalizeForDedup(cleaned);
        if (dedupKey.isEmpty) continue;

        final seen = posSeen.putIfAbsent(pos, () => <String>{});
        final list = posMap.putIfAbsent(pos, () => <String>[]);
        if (!seen.contains(dedupKey) && list.length < 6) {
          seen.add(dedupKey);
          list.add(cleaned);
        }
      }
    }

    return posMap.entries
        .where((e) => e.value.isNotEmpty)
        .map((e) => TranslationGroup(partOfSpeech: e.key, meanings: e.value))
        .toList();
  }

  /// Parses MyMemory response matches, filtering out low-confidence entries,
  /// echoes of the English source word, and noisy long sentences.
  @visibleForTesting
  static List<MyMemoryMatch> parseMyMemoryResponse(
    Map<String, dynamic> data,
    String sourceWord,
  ) {
    final rawMatches = data['matches'];
    if (rawMatches is! List) return [];

    final sourceNorm = normalizeForDedup(sourceWord);
    final List<MyMemoryMatch> results = [];
    final seen = <String>{};

    for (final entry in rawMatches) {
      if (entry is! Map) continue;
      final scoreRaw = entry['match'];
      final double score = scoreRaw is num
          ? scoreRaw.toDouble()
          : (double.tryParse(scoreRaw?.toString() ?? '') ?? 0.0);
      if (score < 0.7) continue;

      final translatedRaw = entry['translation']?.toString() ?? '';
      final cleaned = _cleanDisplayTerm(translatedRaw);
      if (cleaned.isEmpty || cleaned.length > 60) continue;

      final norm = normalizeForDedup(cleaned);
      if (norm.isEmpty || norm == sourceNorm || seen.contains(norm)) continue;
      seen.add(norm);
      results.add(MyMemoryMatch(text: cleaned, matchScore: score));
    }

    results.sort((a, b) => b.matchScore.compareTo(a.matchScore));
    return results;
  }

  /// Merges results from Wiktionary, Google Dictionary (`dt=bd`), and MyMemory
  /// into a deduplicated [WordTranslationResult].
  @visibleForTesting
  static WordTranslationResult? mergeResults({
    required String cleanedWord,
    required List<TranslationGroup> wiktionaryGroups,
    required GoogleDictParsed? googleParsed,
    required List<MyMemoryMatch> myMemoryMatches,
  }) {
    final isPhrase = cleanedWord.contains(' ');
    final Map<String, List<String>> mergedMap = {};
    final Map<String, Set<String>> mergedSeen = {};
    final List<String> sources = [];

    void addTerm(String pos, String term) {
      final clean = _cleanDisplayTerm(term);
      if (clean.isEmpty) return;
      final key = normalizeForDedup(clean);
      if (key.isEmpty) return;
      final normPos = pos.trim().toLowerCase().isEmpty
          ? 'translation'
          : pos.trim().toLowerCase();
      final seen = mergedSeen.putIfAbsent(normPos, () => <String>{});
      final list = mergedMap.putIfAbsent(normPos, () => <String>[]);
      if (!seen.contains(key) && list.length < 6) {
        seen.add(key);
        list.add(clean);
      }
    }

    // Add Wiktionary dictionary meanings
    if (wiktionaryGroups.isNotEmpty) {
      sources.add('Wiktionary');
      for (final g in wiktionaryGroups) {
        for (final m in g.meanings) {
          addTerm(g.partOfSpeech, m);
        }
      }
    }

    // Add Google Dictionary (dt=bd) meanings
    final googleGroups = googleParsed?.groups ?? const [];
    if (googleGroups.isNotEmpty) {
      sources.add('Dictionary');
      for (final g in googleGroups) {
        for (final m in g.meanings) {
          addTerm(g.partOfSpeech, m);
        }
      }
    }

    final bool hasDictGroups = mergedMap.isNotEmpty;

    // For idioms/phrases without dictionary groups, promote high-confidence MyMemory
    // phrase translations ahead of Google's literal single-phrase translation.
    final highConfMyMemory =
        myMemoryMatches.where((m) => m.matchScore >= 0.85).toList();
    if (myMemoryMatches.isNotEmpty) {
      sources.add('MyMemory');
    }

    if (isPhrase && !hasDictGroups && highConfMyMemory.isNotEmpty) {
      for (final m in highConfMyMemory) {
        addTerm('phrase', m.text);
      }
    } else if (myMemoryMatches.isNotEmpty && mergedMap.isEmpty) {
      for (final m in myMemoryMatches.take(4)) {
        addTerm(isPhrase ? 'phrase' : 'translation', m.text);
      }
    } else if (myMemoryMatches.isNotEmpty) {
      // Supplement sparsely populated entries
      final totalCount =
          mergedMap.values.fold<int>(0, (sum, list) => sum + list.length);
      if (totalCount < 3) {
        for (final m in myMemoryMatches.take(3)) {
          addTerm(isPhrase ? 'phrase' : 'translation', m.text);
        }
      }
    }

    // Fallback to Google's primary translation if nothing else matched or to ensure it's present
    final googlePrimary = googleParsed?.primary;
    if (googlePrimary != null && googlePrimary.isNotEmpty) {
      final normPrimary = normalizeForDedup(googlePrimary);
      final alreadyPresent = mergedSeen.values.any((s) => s.contains(normPrimary));
      if (!alreadyPresent) {
        if (mergedMap.isEmpty) {
          sources.add('Translate');
          addTerm(isPhrase ? 'phrase' : 'translation', googlePrimary);
        } else if (!isPhrase && mergedMap.values.fold<int>(0, (s, l) => s + l.length) < 4) {
          addTerm('translation', googlePrimary);
        }
      }
    }

    if (mergedMap.isEmpty) return null;

    final groups = mergedMap.entries
        .where((e) => e.value.isNotEmpty)
        .map((e) => TranslationGroup(partOfSpeech: e.key, meanings: e.value))
        .toList();

    // Build topMeanings (up to 4 distinct translations across POS groups)
    final List<String> topMeanings = [];
    final Set<String> topSeen = {};
    void addTop(String term) {
      if (topMeanings.length >= 4) return;
      final key = normalizeForDedup(term);
      if (key.isEmpty || topSeen.contains(key)) return;
      topSeen.add(key);
      topMeanings.add(term);
    }

    // Prioritize high-confidence MyMemory phrase translation first for idioms without dict groups
    if (isPhrase && !hasDictGroups && highConfMyMemory.isNotEmpty) {
      for (final m in highConfMyMemory) {
        addTop(m.text);
      }
    }

    // Round-robin pick first meaning from each POS group so noun + verb both appear
    int maxLen = 0;
    for (final g in groups) {
      if (g.meanings.length > maxLen) maxLen = g.meanings.length;
    }
    for (int i = 0; i < maxLen && topMeanings.length < 4; i++) {
      for (final g in groups) {
        if (i < g.meanings.length) {
          addTop(g.meanings[i]);
        }
      }
    }

    if (topMeanings.isEmpty) return null;

    return WordTranslationResult(
      primary: topMeanings.first,
      topMeanings: topMeanings,
      groups: groups,
      source: sources.toSet().join(' • '),
    );
  }

  Future<GoogleDictParsed?> _fetchGoogleDict(String query, String lang) async {
    try {
      final url = Uri.parse(
        'https://translate.googleapis.com/translate_a/single'
        '?client=gtx&sl=en&tl=$lang&dt=t&dt=bd&q=${Uri.encodeComponent(query)}',
      );
      final response = await http
          .get(url, headers: {'User-Agent': _userAgent})
          .timeout(const Duration(seconds: 4));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return parseGoogleDictResponse(data);
      }
    } catch (_) {}
    return null;
  }

  Future<List<TranslationGroup>> _fetchWiktionary(
    String query,
    String lang,
  ) async {
    try {
      final url = Uri.parse(
        'https://en.wiktionary.org/w/api.php'
        '?action=parse&page=${Uri.encodeComponent(query)}&prop=wikitext&format=json',
      );
      final response = await http
          .get(url, headers: {'User-Agent': _userAgent})
          .timeout(const Duration(seconds: 4));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map && data['parse'] is Map) {
          final wt = data['parse']['wikitext']?['*']?.toString() ?? '';
          if (wt.isNotEmpty) {
            return parseWiktionaryWikitext(wt, lang);
          }
        }
      }
    } catch (_) {}
    return const [];
  }

  Future<List<MyMemoryMatch>> _fetchMyMemory(String query, String lang) async {
    try {
      final url = Uri.parse(
        'https://api.mymemory.translated.net/get'
        '?q=${Uri.encodeComponent(query)}&langpair=en|$lang',
      );
      final response = await http
          .get(url, headers: {'User-Agent': _userAgent})
          .timeout(const Duration(seconds: 4));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic>) {
          return parseMyMemoryResponse(data, query);
        }
      }
    } catch (_) {}
    return const [];
  }

  /// Fetches rich multi-definition translations from the keyless dictionary stack
  /// (Wiktionary + Google Dictionary mode `dt=bd` + MyMemory idiom fallback).
  Future<WordTranslationResult?> translateRich(
    String word, {
    String? targetLang,
  }) async {
    final lang = targetLang ?? SettingsService().translationLanguage;
    if (lang == 'off' || lang.trim().isEmpty) return null;

    final cleanedRaw = BlankMasker.cleanEntry(word).trim().toLowerCase();
    final query = cleanedRaw.isNotEmpty ? cleanedRaw : word.trim().toLowerCase();
    if (query.isEmpty) return null;

    final cacheKey = '$_cachePrefix${lang}_$query';

    // 1. Check in-memory cache
    if (_richMemoryCache.containsKey(cacheKey)) {
      return _richMemoryCache[cacheKey];
    }

    // 2. Check versioned SharedPreferences cache
    await _ensurePrefs();
    final cachedJson = _prefs?.getString(cacheKey);
    if (cachedJson != null && cachedJson.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(cachedJson);
        if (decoded is Map<String, dynamic>) {
          final parsed = WordTranslationResult.fromJson(decoded);
          if (parsed.topMeanings.isNotEmpty) {
            _richMemoryCache[cacheKey] = parsed;
            return parsed;
          }
        }
      } catch (_) {}
    }

    // 3. Query Wiktionary + Google Dictionary (dt=bd) in parallel
    final results = await Future.wait([
      _fetchGoogleDict(query, lang),
      _fetchWiktionary(query, lang),
    ]);
    final googleParsed = results[0] as GoogleDictParsed?;
    final wiktionaryGroups = results[1] as List<TranslationGroup>;

    final dictCount =
        wiktionaryGroups.fold<int>(0, (sum, g) => sum + g.meanings.length) +
            (googleParsed?.groups.fold<int>(
                  0,
                  (sum, g) => sum + g.meanings.length,
                ) ??
                0);

    // 4. Query MyMemory fallback for idioms/phrases or sparse dictionary hits
    List<MyMemoryMatch> myMemoryMatches = const [];
    if (query.contains(' ') || dictCount < 2) {
      myMemoryMatches = await _fetchMyMemory(query, lang);
    }

    final merged = mergeResults(
      cleanedWord: query,
      wiktionaryGroups: wiktionaryGroups,
      googleParsed: googleParsed,
      myMemoryMatches: myMemoryMatches,
    );

    if (merged != null && merged.topMeanings.isNotEmpty) {
      _richMemoryCache[cacheKey] = merged;
      await _prefs?.setString(cacheKey, jsonEncode(merged.toJson()));
    }
    return merged;
  }

  /// Convenience wrapper returning a compact multi-meaning summary string.
  Future<String?> translate(String word, {String? targetLang}) async {
    final result = await translateRich(word, targetLang: targetLang);
    if (result == null || result.topMeanings.isEmpty) return null;
    return result.topMeanings.join(' • ');
  }
}
