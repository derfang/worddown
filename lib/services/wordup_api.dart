import 'dart:convert';
import 'encryption_service.dart';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:archive/archive.dart';
import 'package:path_provider/path_provider.dart';
import 'progress_service.dart';
import 'database_service.dart';
import 'edge_tts_service.dart';
import 'settings_service.dart';
import 'media_cache_service.dart';
import '../models/word.dart';
Map<String, dynamic> _decodeJsonMap(String content) {
  return json.decode(content) as Map<String, dynamic>;
}

Map<String, dynamic> _parseZannHtml(String html) {
  final Map<String, dynamic> data = {};
  final jsonRegex = RegExp(r'<script id="__NEXT_DATA__" type="application/json"[^>]*>([\s\S]*?)</script>');
  final jsonMatch = jsonRegex.firstMatch(html);
  
  if (jsonMatch != null) {
    final jsonStr = jsonMatch.group(1)!;
    final nextData = json.decode(jsonStr);
    final pageProps = nextData['props']?['pageProps'];
    
    if (pageProps != null) {
      if (pageProps['quotes'] != null) {
        data['ZannQuotes'] = pageProps['quotes'];
      }
      if (pageProps['senses'] != null) {
        data['ZannSenses'] = pageProps['senses'];
      }
    }
  }
  return data;
}

Map<String, dynamic> _decodeGzipBytes(List<int> bytes) {
  String jsonString;
  if (bytes.length >= 2 && bytes[0] == 0x1F && bytes[1] == 0x8B) {
    final decompressed = GZipDecoder().decodeBytes(bytes);
    jsonString = utf8.decode(decompressed);
  } else {
    jsonString = utf8.decode(bytes);
  }
  return json.decode(jsonString) as Map<String, dynamic>;
}

class WordupApi {
  static final String _token = EncryptionService.decryptString('+af/iXwKxqZD7kKqV20wJYIV908a3oM1/VoQfveGmXXWRs2AZlEx3Np4BzXarCpL');
  static final Map<String, Map<String, dynamic>> _webMemoryCache = {};
  static final http.Client _client = http.Client();

  /// Clears the in-memory cache
  static void clearMemoryCache() {
    _webMemoryCache.clear();
  }
  
  static Future<File> _getLocalFile(String filename) async {
    final dir = await getApplicationDocumentsDirectory();
    final cacheDir = Directory('${dir.path}/wordup_cache');
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }
    return File('${cacheDir.path}/$filename');
  }

  static bool _isValidWordData(Map<String, dynamic>? data) {
    if (data == null || data.isEmpty) return false;
    final senses = data['Senses'];
    return senses is List && senses.isNotEmpty;
  }

  static Future<Map<String, dynamic>> fetchWordData(
    String wordId, {
    String? wordText,
    bool isPrefetch = false,
    bool persistToDisk = true,
    void Function(Map<String, dynamic> extraData)? onExtraDataLoaded,
  }) async {
    Map<String, dynamic>? data;
    bool needsCdnFetch = false;
    File? localFile;

    // 1. Load local cache with integrity check
    if (kIsWeb) {
      if (_webMemoryCache.containsKey(wordId) && _isValidWordData(_webMemoryCache[wordId])) {
        data = _webMemoryCache[wordId]!;
      } else {
        _webMemoryCache.remove(wordId);
        needsCdnFetch = true;
      }
    } else {
      localFile = await _getLocalFile('$wordId.json');
      if (await localFile.exists()) {
        try {
          if (await localFile.length() > 2) {
            final contents = await localFile.readAsString();
            final decoded = await compute(_decodeJsonMap, contents);
            if (_isValidWordData(decoded)) {
              data = decoded;
              print('💾 [WordupApi] Word $wordId ${wordText != null ? "(\"$wordText\") " : ""}loaded instantly from LOCAL CACHE');
            } else {
              print('⚠️ [WordupApi] Corrupt or incomplete cache for word $wordId (missing Senses). Purging file and re-fetching.');
              try { await localFile.delete(); } catch (_) {}
              needsCdnFetch = true;
            }
          } else {
            print('⚠️ [WordupApi] Empty cache file for word $wordId. Purging file and re-fetching.');
            try { await localFile.delete(); } catch (_) {}
            needsCdnFetch = true;
          }
        } catch (e) {
          print('⚠️ [WordupApi] Failed to parse cached JSON for word $wordId: $e. Purging file.');
          try { await localFile.delete(); } catch (_) {}
          needsCdnFetch = true;
        }
      } else {
        needsCdnFetch = true;
      }
    }

    // 2. Fetch from network (WordUp CDN first, GitHub Cloud REST API fallback)
    if (needsCdnFetch) {
      data = await _downloadWord(wordId, wordText: wordText);
      if (_isValidWordData(data)) {
        if (persistToDisk && !kIsWeb && localFile != null) {
          await localFile.writeAsString(json.encode(data));
        }
        if (kIsWeb) _webMemoryCache[wordId] = data;
      } else {
        print('❌ [WordupApi] Network fetch for word $wordId failed or returned invalid data. NOT caching failure.');
      }
    }

    // 3. Fetch Zann data for illustrations & extra quotes (only if base word data is valid)
    if (wordText != null && data != null && _isValidWordData(data)) {
      final currentData = data;
      if (!currentData.containsKey('ZannSenses') || !currentData.containsKey('ZannQuotes')) {
        if (isPrefetch) {
          // When prefetching, await Zann data so WordData is populated with sense image URLs
          try {
            final zannData = await _fetchZannDataOnly(wordText);
            if (zannData.isNotEmpty) {
              if (zannData.containsKey('ZannQuotes')) currentData['ZannQuotes'] = zannData['ZannQuotes'];
              if (zannData.containsKey('ZannSenses')) currentData['ZannSenses'] = zannData['ZannSenses'];
              if (persistToDisk && !kIsWeb && localFile != null && _isValidWordData(currentData)) {
                await localFile.writeAsString(json.encode(currentData));
              }
            }
          } catch (_) {}
        } else {
          _fetchZannDataOnly(wordText).then((zannData) async {
            if (zannData.isNotEmpty) {
              if (zannData.containsKey('ZannQuotes')) currentData['ZannQuotes'] = zannData['ZannQuotes'];
              if (zannData.containsKey('ZannSenses')) currentData['ZannSenses'] = zannData['ZannSenses'];
              if (persistToDisk && !kIsWeb && localFile != null && _isValidWordData(currentData)) {
                await localFile.writeAsString(json.encode(currentData));
              }
              if (onExtraDataLoaded != null) {
                onExtraDataLoaded(zannData);
              }
            }
          }).catchError((_) {});
        }
      }
    }
    
    if (!isPrefetch) {
      _triggerBackgroundPrefetch();
    }
    return data ?? {};
  }

  static Future<void> _triggerBackgroundPrefetch() async {
    try {
      final progress = ProgressService();
      
      final candidateIds = <int>{
        ...progress.queuedWordsToLearn,
        ...progress.learningWords.map((p) => p.wordId),
      };
      
      int prefetchedCount = 0;
      for (final id in candidateIds) {
        if (prefetchedCount >= 2) break;
        
        bool isCached = false;
        if (kIsWeb) {
          isCached = _webMemoryCache.containsKey(id.toString());
        } else {
          final file = await _getLocalFile('$id.json');
          isCached = await file.exists();
        }
        
        if (!isCached) {
          final word = DatabaseService.getWordById(id);
          _downloadAndCacheWord(id.toString(), wordText: word?.text);
          prefetchedCount++;
        }
      }
    } catch (e) {
      print('Background prefetch failed: $e');
    }
  }

  static Future<void> _downloadAndCacheWord(String wordId, {String? wordText}) async {
    try {
      await fetchWordData(wordId, wordText: wordText, isPrefetch: true);
    } catch (e) {
      // Silent failure
    }
  }

  /// Proactively prefetches and caches WordData JSON, media illustrations, and pronunciation audio.
  /// Designed for review and learning sessions to ensure instant next-word loading.
  static Future<void> prefetchWord(
    int wordId, {
    bool includeMedia = true,
    bool includeAudio = true,
  }) async {
    try {
      final word = DatabaseService.getWordById(wordId);
      final wordText = word?.text;
      
      // 1. Fetch JSON definitions
      final json = await fetchWordData(wordId.toString(), wordText: wordText, isPrefetch: true);
      
      // 2. Cache media (images & video thumbnails)
      if (includeMedia && json.isNotEmpty) {
        try {
          final wordData = WordData.fromJson(wordId, json);
          // Fire and forget media caching
          MediaCacheService.cacheWordMedia(wordId, wordData).catchError((_) {});
        } catch (_) {}
      }

      // 3. Cache dictionary pronunciation audio
      if (includeAudio && wordText != null && wordText.isNotEmpty) {
        try {
          // Preload US dictionary pronunciation
          getAudioPath(wordId.toString(), wordText: wordText, isUk: false, useGoogleTts: false).catchError((_) => '');
        } catch (_) {}
      }
    } catch (_) {
      // Background prefetch should fail silently without throwing
    }
  }

  static Future<Map<String, dynamic>> _fetchZannDataOnly(String wordText) async {
    try {
      final zannRoot = wordText.toLowerCase().replaceAll(' ', '-');
      final url = Uri.parse('${EncryptionService.decryptString('4SARJC22cy8Xc8tGNtqJXytZeeNhNbFt9NzS1+kNQeQ6xCPSemgLBlTS6jrRzkT7')}$zannRoot');
      final response = await _client.get(url, headers: {'accept': 'text/html'}).timeout(const Duration(seconds: 4));
      if (response.statusCode == 200) {
        // Run heavy Regex and JSON decode in background!
        return await compute(_parseZannHtml, response.body);
      }
    } catch (e) {
      print('Error fetching zann.app data: $e');
    }
    return {};
  }

  static const String _githubApiBaseUrl = 'https://raw.githubusercontent.com/derfang/worddown/api/words';

  static Future<Map<String, dynamic>?> _fetchFromGithubApi(String wordId, {String? wordText}) async {
    try {
      final url = Uri.parse('$_githubApiBaseUrl/$wordId.enc');
      final response = await _client.get(url).timeout(const Duration(seconds: 4));
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        final decryptedJson = EncryptionService.decryptFile(response.bodyBytes);
        final decoded = json.decode(decryptedJson);
        if (decoded is Map<String, dynamic>) {
          print('🌐 [WordupApi] SUCCESS: Word $wordId ${wordText != null ? "(\"$wordText\") " : ""}loaded from GITHUB CLOUD REST API (${response.bodyBytes.length} bytes decrypted)');
          return decoded;
        }
      }
    } catch (_) {
      // Silently continue to CDN fallback if not found on GitHub API
    }
    return null;
  }

  static Future<Map<String, dynamic>> _downloadWord(String wordId, {String? wordText}) async {
    // 1. Prioritize WordUp CDN (has 100% of all 25,000 words ready in .gz, downloads in ~200ms)
    try {
      final cdnData = await _downloadAndExtractFromCdn(wordId);
      if (cdnData.isNotEmpty) {
        return cdnData;
      }
    } catch (e) {
      print('⚡ [WordupApi] CDN fetch failed for $wordId: $e, trying GitHub Cloud fallback...');
    }

    // 2. Fallback to GitHub Cloud REST API endpoint
    final githubData = await _fetchFromGithubApi(wordId, wordText: wordText);
    if (githubData != null && githubData.isNotEmpty) {
      return githubData;
    }
    return {};
  }

  /// Sends a live test ping to the GitHub REST API and tests decryption
  static Future<Map<String, dynamic>> testCloudApi() async {
    final stopwatch = Stopwatch()..start();
    try {
      final url = Uri.parse('$_githubApiBaseUrl/1111.enc?t=${DateTime.now().millisecondsSinceEpoch}');
      final response = await _client.get(url).timeout(const Duration(seconds: 5));
      stopwatch.stop();
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        final decryptedJson = EncryptionService.decryptFile(response.bodyBytes);
        final decoded = json.decode(decryptedJson);
        if (decoded is Map<String, dynamic>) {
          return {
            'success': true,
            'latencyMs': stopwatch.elapsedMilliseconds,
            'bytes': response.bodyBytes.length,
            'word': 'the',
            'senses': (decoded['Senses'] as List?)?.length ?? 0,
          };
        }
      }
      return {
        'success': false,
        'error': 'HTTP ${response.statusCode}: ${response.reasonPhrase}',
        'latencyMs': stopwatch.elapsedMilliseconds,
      };
    } catch (e) {
      stopwatch.stop();
      return {
        'success': false,
        'error': e.toString(),
        'latencyMs': stopwatch.elapsedMilliseconds,
      };
    }
  }

  /// Clears local word JSON cache so words can be re-fetched from cloud
  static Future<int> clearLocalCache() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final cacheDir = Directory('${dir.path}/wordup_cache');
      if (await cacheDir.exists()) {
        final files = cacheDir.listSync();
        final count = files.length;
        await cacheDir.delete(recursive: true);
        _webMemoryCache.clear();
        return count;
      }
    } catch (_) {}
    return 0;
  }

  static Future<Map<String, dynamic>> _downloadAndExtractFromCdn(String wordId) async {
    final url = Uri.parse('${EncryptionService.decryptString('jztRb7JU7U8xmVZO/HBR834pGw+vGK/tS7vtgmIvF5Lldr15UJj7QCOpJONlEQuY')}$wordId.gz?t=$_token');
    final response = await _client.get(url, headers: {
      'accept': '*/*',
      'origin': EncryptionService.decryptString('mo9kn0ePoTbvnQQlU46vuynFwAIG3ToauncQc16fxXo='),
      'referer': EncryptionService.decryptString('mo9kn0ePoTbvnQQlU46vu907Y7vVNYhvjE7ffCxYHj0='),
      'x-wordup-app-id': EncryptionService.decryptString('CAORgS8bg7cfoT5xXdrRGA=='),
      'x-wordup-source': EncryptionService.decryptString('pCnmcu9hiQZvgO+c56SoCQ==')
    }).timeout(const Duration(seconds: 5));

    if (response.statusCode != 200) {
      throw Exception('Failed to fetch from WordUp CDN: ${response.statusCode}');
    }

    // Run heavy GZIP and JSON decode in background!
    return await compute(_decodeGzipBytes, response.bodyBytes);
  }

  /// Automatically clean up any legacy persistent TTS audio cache directory
  static void purgeLegacyTtsCache() {
    if (!kIsWeb) {
      getApplicationDocumentsDirectory().then((dir) {
        final cacheDir = Directory('${dir.path}/wordup_audio_cache');
        if (cacheDir.existsSync()) {
          cacheDir.deleteSync(recursive: true);
        }
      }).catchError((_) {});
    }
  }

  static Future<String> getAudioPath(String wordId, {String? wordText, required bool isUk, required bool useGoogleTts}) async {
    final text = wordText ?? 'word';
    final lang = isUk ? 'en-uk' : 'en-us';
    
    if (useGoogleTts) {
      return _fetchGoogleSentenceAudio(text, isUk: isUk);
    } else {
      // Use Microsoft Edge Neural TTS with dedicated clear dictionary voices:
      // en-US-JennyNeural (US) and en-GB-SoniaNeural (UK)
      final voice = isUk ? 'en-GB-SoniaNeural' : 'en-US-JennyNeural';

      // Check existing cached audio file first
      final file = await _getLocalFile('${wordId}_dict_$lang.mp3');
      if (!kIsWeb && await file.exists()) {
        if (await file.length() > 0) {
          return file.path;
        } else {
          try { await file.delete(); } catch (_) {}
        }
      }

      try {
        final audioBytes = await EdgeTtsService.synthesize(
          text,
          isUk: isUk,
          voice: voice,
          timeout: const Duration(seconds: 4),
        );

        if (audioBytes.isNotEmpty) {
          if (kIsWeb) {
            return 'data:audio/mp3;base64,${base64Encode(audioBytes)}';
          }
          await file.writeAsBytes(audioBytes);
          return file.path;
        }
      } catch (e) {
        print('Edge Neural TTS failed for "$text" ($e), falling back to Google TTS...');
      }

      // Fallback to Google Translate TTS if Edge synthesis is unreachable or times out
      try {
        final googleAudio = await _fetchGoogleSentenceAudio(text, isUk: isUk);
        if (!kIsWeb && googleAudio.startsWith('data:audio/mp3;base64,')) {
          final b64 = googleAudio.substring('data:audio/mp3;base64,'.length);
          final bytes = base64Decode(b64);
          if (bytes.isNotEmpty) {
            await file.writeAsBytes(bytes);
            return file.path;
          }
        }
        return googleAudio;
      } catch (e) {
        print('Google TTS fallback failed for "$text" ($e)');
        return '';
      }
    }
  }

  static List<String> _splitTextForTts(String text, {int maxChunkLength = 200}) {
    final List<String> chunks = [];
    final sentences = text.split(RegExp(r'(?<=[.;:?!,])\s+'));
    
    String current = '';
    for (var s in sentences) {
      final candidate = current.isEmpty ? s : '$current $s';
      if (candidate.length <= maxChunkLength) {
        current = candidate;
      } else {
        if (current.isNotEmpty) chunks.add(current);
        if (s.length > maxChunkLength) {
          final words = s.split(' ');
          current = '';
          for (var w in words) {
            final wordCandidate = current.isEmpty ? w : '$current $w';
            if (wordCandidate.length <= maxChunkLength) {
              current = wordCandidate;
            } else {
              if (current.isNotEmpty) chunks.add(current);
              current = w;
            }
          }
        } else {
          current = s;
        }
      }
    }
    if (current.isNotEmpty) chunks.add(current);
    return chunks;
  }

  static Future<String> _fetchGoogleSentenceAudio(String text, {required bool isUk}) async {
    final lang = isUk ? 'en-uk' : 'en-us';
    final decryptedBase = EncryptionService.decryptString('GMYdOcvHclMrN1/WjlGrHmOwZw4A0OLl4lrHfVFiDFo5ADRT1LBAE6dONVg+MdLjfWI2EojCarPcBZiHivvBCA==');
    final effectiveBase = decryptedBase.startsWith('http') 
        ? decryptedBase 
        : 'https://translate.google.com/translate_tts?ie=UTF-8&tl=';
    final baseUrl = '$effectiveBase$lang&client=tw-ob&q=';
    
    final chunks = (text.length <= 200) ? [text] : _splitTextForTts(text, maxChunkLength: 200);

    // Fetch all chunks in parallel with a browser User-Agent to avoid HTTP 403 blocks
    final headers = {
      'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36',
    };

    final responses = await Future.wait(
      chunks.map((chunk) {
        final url = '$baseUrl${Uri.encodeComponent(chunk)}';
        return http.get(Uri.parse(url), headers: headers).timeout(const Duration(seconds: 5));
      }),
    );

    final List<int> combinedBytes = [];
    for (var response in responses) {
      if (response.statusCode == 200) {
        combinedBytes.addAll(response.bodyBytes);
      } else {
        throw Exception('Failed to load Google TTS audio chunk (${response.statusCode})');
      }
    }

    if (combinedBytes.isNotEmpty) {
      return 'data:audio/mp3;base64,${base64Encode(combinedBytes)}';
    }
    throw Exception('Failed to load Google TTS audio');
  }

  static Future<String> getSentenceAudioPath(String text, {required bool isUk}) async {
    final settings = SettingsService();
    final enableEdge = settings.enableEdgeTts;
    final enableGoogle = settings.enableGoogleTts;

    bool useEdge = true;
    if (enableEdge && enableGoogle) {
      if (text.trim().length > 120) {
        useEdge = true;
      } else {
        useEdge = true; // Prefer Edge Neural for high fidelity
      }
    } else if (enableEdge) {
      useEdge = true;
    } else {
      useEdge = false;
    }

    if (useEdge) {
      try {
        final audioBytes = await EdgeTtsService.synthesize(
          text,
          isUk: isUk,
          timeout: const Duration(seconds: 4),
        );
        if (audioBytes.isNotEmpty) {
          return 'data:audio/mp3;base64,${base64Encode(audioBytes)}';
        }
      } catch (e) {
        print('Edge TTS failed ($e), falling back to Google TTS...');
        if (!enableGoogle) {
          rethrow;
        }
      }
    }

    return await _fetchGoogleSentenceAudio(text, isUk: isUk);
  }

}