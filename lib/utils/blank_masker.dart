class MaskResult {
  final String maskedText;
  final bool didMask;

  const MaskResult(this.maskedText, this.didMask);
}

class _ParsedEntry {
  final List<List<String>> segments;
  final String cleanedText;

  const _ParsedEntry({
    required this.segments,
    required this.cleanedText,
  });

  List<String> get allTokens => segments.expand((s) => s).toList();
  bool get hasInternalGap => segments.length >= 2;
}

class BlankMasker {
  static final RegExp _parentheticalRegex = RegExp(r'\([^)]*\)');
  static final RegExp _whitespaceRegex = RegExp(r'\s+');
  static final RegExp _outerPunctRegex = RegExp(r'^[,;:\.\s]+|[,;:\.\s]+$');

  static const Set<String> _placeholderSingles = {
    'somebody',
    'something',
    'someone',
    'oneself',
    'yourself',
    'himself',
    'herself',
    'itself',
    'ourselves',
    'themselves',
    'sb',
    'sth',
    'etc',
    'etc.',
    "one's",
    "somebody's",
    "someone's",
    "sb's",
    "sth's",
  };

  static const Set<String> _functionWords = {
    'a',
    'an',
    'the',
    'at',
    'in',
    'on',
    'of',
    'to',
    'for',
    'by',
    'up',
    'out',
    'off',
    'with',
    'into',
    'onto',
    'over',
    'from',
    'down',
    'back',
    'away',
    'about',
    'as',
    'through',
    'under',
    'around',
    'after',
    'before',
    'without',
    'and',
    'or',
    'but',
    'if',
    'so',
    'than',
    'not',
    'no',
    'it',
    'its',
  };

  static const Set<String> _vowels = {'a', 'e', 'i', 'o', 'u'};

  static const Map<String, List<String>> _irregularForms = {
    // Core verbs
    'be': ['be', 'am', 'is', 'are', 'was', 'were', 'been', 'being'],
    'have': ['have', 'has', 'had', 'having'],
    'do': ['do', 'does', 'did', 'done', 'doing'],
    'go': ['go', 'goes', 'went', 'gone', 'going'],
    'take': ['take', 'takes', 'took', 'taken', 'taking'],
    'give': ['give', 'gives', 'gave', 'given', 'giving'],
    'make': ['make', 'makes', 'made', 'making'],
    'get': ['get', 'gets', 'got', 'gotten', 'getting'],
    'keep': ['keep', 'keeps', 'kept', 'keeping'],
    'run': ['run', 'runs', 'ran', 'running'],
    'come': ['come', 'comes', 'came', 'coming'],
    'see': ['see', 'sees', 'saw', 'seen', 'seeing'],
    'know': ['know', 'knows', 'knew', 'known', 'knowing'],
    'say': ['say', 'says', 'said', 'saying'],
    'think': ['think', 'thinks', 'thought', 'thinking'],
    'find': ['find', 'finds', 'found', 'finding'],
    'tell': ['tell', 'tells', 'told', 'telling'],
    'become': ['become', 'becomes', 'became', 'becoming'],
    'show': ['show', 'shows', 'showed', 'shown', 'showing'],
    'leave': ['leave', 'leaves', 'left', 'leaving'],
    'feel': ['feel', 'feels', 'felt', 'feeling'],
    'put': ['put', 'puts', 'putting'],
    'bring': ['bring', 'brings', 'brought', 'bringing'],
    'begin': ['begin', 'begins', 'began', 'begun', 'beginning'],
    'hold': ['hold', 'holds', 'held', 'holding'],
    'write': ['write', 'writes', 'wrote', 'written', 'writing'],
    'stand': ['stand', 'stands', 'stood', 'standing'],
    'hear': ['hear', 'hears', 'heard', 'hearing'],
    'let': ['let', 'lets', 'letting'],
    'mean': ['mean', 'means', 'meant', 'meaning'],
    'set': ['set', 'sets', 'setting'],
    'meet': ['meet', 'meets', 'met', 'meeting'],
    'pay': ['pay', 'pays', 'paid', 'paying'],
    'sit': ['sit', 'sits', 'sat', 'sitting'],
    'speak': ['speak', 'speaks', 'spoke', 'spoken', 'speaking'],
    'lie': ['lie', 'lies', 'lay', 'lain', 'lied', 'lying'],
    'lay': ['lay', 'lays', 'laid', 'laying'],
    'lead': ['lead', 'leads', 'led', 'leading'],
    'read': ['read', 'reads', 'reading'],
    'grow': ['grow', 'grows', 'grew', 'grown', 'growing'],
    'lose': ['lose', 'loses', 'lost', 'losing'],
    'fall': ['fall', 'falls', 'fell', 'fallen', 'falling'],
    'send': ['send', 'sends', 'sent', 'sending'],
    'build': ['build', 'builds', 'built', 'building'],
    'understand': ['understand', 'understands', 'understood', 'understanding'],
    'draw': ['draw', 'draws', 'drew', 'drawn', 'drawing'],
    'break': ['break', 'breaks', 'broke', 'broken', 'breaking'],
    'spend': ['spend', 'spends', 'spent', 'spending'],
    'cut': ['cut', 'cuts', 'cutting'],
    'rise': ['rise', 'rises', 'rose', 'risen', 'rising'],
    'drive': ['drive', 'drives', 'drove', 'driven', 'driving'],
    'buy': ['buy', 'buys', 'bought', 'buying'],
    'wear': ['wear', 'wears', 'wore', 'worn', 'wearing'],
    'choose': ['choose', 'chooses', 'chose', 'chosen', 'choosing'],
    'seek': ['seek', 'seeks', 'sought', 'seeking'],
    'throw': ['throw', 'throws', 'threw', 'thrown', 'throwing'],
    'catch': ['catch', 'catches', 'caught', 'catching'],
    'deal': ['deal', 'deals', 'dealt', 'dealing'],
    'win': ['win', 'wins', 'won', 'winning'],
    'forget': ['forget', 'forgets', 'forgot', 'forgotten', 'forgetting'],
    'hang': ['hang', 'hangs', 'hung', 'hanged', 'hanging'],
    'strike': ['strike', 'strikes', 'struck', 'stricken', 'striking'],
    'shake': ['shake', 'shakes', 'shook', 'shaken', 'shaking'],
    'fly': ['fly', 'flies', 'flew', 'flown', 'flying'],
    'drink': ['drink', 'drinks', 'drank', 'drunk', 'drinking'],
    'sing': ['sing', 'sings', 'sang', 'sung', 'singing'],
    'swim': ['swim', 'swims', 'swam', 'swum', 'swimming'],
    'ring': ['ring', 'rings', 'rang', 'rung', 'ringing'],
    'sink': ['sink', 'sinks', 'sank', 'sunk', 'sunken', 'sinking'],
    'spring': ['spring', 'springs', 'sprang', 'sprung', 'springing'],
    'steal': ['steal', 'steals', 'stole', 'stolen', 'stealing'],
    'tear': ['tear', 'tears', 'tore', 'torn', 'tearing'],
    'wake': ['wake', 'wakes', 'woke', 'woken', 'waking'],
    'weave': ['weave', 'weaves', 'wove', 'woven', 'weaving'],
    'weep': ['weep', 'weeps', 'wept', 'weeping'],
    'hide': ['hide', 'hides', 'hid', 'hidden', 'hiding'],
    'bite': ['bite', 'bites', 'bit', 'bitten', 'biting'],
    'blow': ['blow', 'blows', 'blew', 'blown', 'blowing'],
    'burn': ['burn', 'burns', 'burnt', 'burned', 'burning'],
    'cost': ['cost', 'costs', 'costing'],
    'creep': ['creep', 'creeps', 'crept', 'creeping'],
    'dig': ['dig', 'digs', 'dug', 'digging'],
    'dream': ['dream', 'dreams', 'dreamt', 'dreamed', 'dreaming'],
    'eat': ['eat', 'eats', 'ate', 'eaten', 'eating'],
    'feed': ['feed', 'feeds', 'fed', 'feeding'],
    'fight': ['fight', 'fights', 'fought', 'fighting'],
    'flee': ['flee', 'flees', 'fled', 'fleeing'],
    'forbid': ['forbid', 'forbids', 'forbade', 'forbidden', 'forbidding'],
    'forgive': ['forgive', 'forgives', 'forgave', 'forgiven', 'forgiving'],
    'freeze': ['freeze', 'freezes', 'froze', 'frozen', 'freezing'],
    'grind': ['grind', 'grinds', 'ground', 'grinding'],
    'hit': ['hit', 'hits', 'hitting'],
    'hurt': ['hurt', 'hurts', 'hurting'],
    'kneel': ['kneel', 'kneels', 'knelt', 'kneeled', 'kneeling'],
    'knit': ['knit', 'knits', 'knitted', 'knitting'],
    'lean': ['lean', 'leans', 'leant', 'leaned', 'leaning'],
    'leap': ['leap', 'leaps', 'leapt', 'leaped', 'leaping'],
    'learn': ['learn', 'learns', 'learnt', 'learned', 'learning'],
    'lend': ['lend', 'lends', 'lent', 'lending'],
    'light': ['light', 'lights', 'lit', 'lighted', 'lighting'],
    'mistake': ['mistake', 'mistakes', 'mistook', 'mistaken', 'mistaking'],
    'overcome': ['overcome', 'overcomes', 'overcame', 'overcoming'],
    'prove': ['prove', 'proves', 'proved', 'proven', 'proving'],
    'quit': ['quit', 'quits', 'quitted', 'quitting'],
    'ride': ['ride', 'rides', 'rode', 'ridden', 'riding'],
    'saw': ['saw', 'saws', 'sawed', 'sawn', 'sawing'],
    'sell': ['sell', 'sells', 'sold', 'selling'],
    'sew': ['sew', 'sews', 'sewed', 'sewn', 'sewing'],
    'shed': ['shed', 'sheds', 'shedding'],
    'shine': ['shine', 'shines', 'shone', 'shined', 'shining'],
    'shoot': ['shoot', 'shoots', 'shot', 'shooting'],
    'shrink': ['shrink', 'shrinks', 'shrank', 'shrunk', 'shrinking'],
    'shut': ['shut', 'shuts', 'shutting'],
    'slide': ['slide', 'slides', 'slid', 'sliding'],
    'sling': ['sling', 'slings', 'slung', 'slinging'],
    'slit': ['slit', 'slits', 'slitting'],
    'smell': ['smell', 'smells', 'smelt', 'smelled', 'smelling'],
    'sow': ['sow', 'sows', 'sowed', 'sown', 'sowing'],
    'spell': ['spell', 'spells', 'spelt', 'spelled', 'spelling'],
    'spill': ['spill', 'spills', 'spilt', 'spilled', 'spilling'],
    'spin': ['spin', 'spins', 'spun', 'spinning'],
    'spit': ['spit', 'spits', 'spat', 'spitting'],
    'split': ['split', 'splits', 'splitting'],
    'spoil': ['spoil', 'spoils', 'spoilt', 'spoiled', 'spoiling'],
    'spread': ['spread', 'spreads', 'spreading'],
    'stick': ['stick', 'sticks', 'stuck', 'sticking'],
    'sting': ['sting', 'stings', 'stung', 'stinging'],
    'stink': ['stink', 'stinks', 'stank', 'stunk', 'stinking'],
    'stride': ['stride', 'strides', 'strode', 'stridden', 'striding'],
    'string': ['string', 'strings', 'strung', 'stringing'],
    'strive': ['strive', 'strives', 'strove', 'striven', 'striving'],
    'swear': ['swear', 'swears', 'swore', 'sworn', 'swearing'],
    'sweep': ['sweep', 'sweeps', 'swept', 'sweeping'],
    'swell': ['swell', 'swells', 'swelled', 'swollen', 'swelling'],
    'swing': ['swing', 'swings', 'swung', 'swinging'],
    'teach': ['teach', 'teaches', 'taught', 'teaching'],
    'tread': ['tread', 'treads', 'trod', 'trodden', 'treading'],
    'undertake': ['undertake', 'undertakes', 'undertook', 'undertaken', 'undertaking'],
    'upset': ['upset', 'upsets', 'upsetting'],
    'wind': ['wind', 'winds', 'wound', 'winding'],
    'withdraw': ['withdraw', 'withdraws', 'withdrew', 'withdrawn', 'withdrawing'],
    'wring': ['wring', 'wrings', 'wrung', 'wringing'],
    'beat': ['beat', 'beats', 'beaten', 'beating'],
    'bend': ['bend', 'bends', 'bent', 'bending'],
    'bet': ['bet', 'bets', 'betting'],
    'bind': ['bind', 'binds', 'bound', 'binding'],
    'bleed': ['bleed', 'bleeds', 'bled', 'bleeding'],
    'breed': ['breed', 'breeds', 'bred', 'breeding'],
    'broadcast': ['broadcast', 'broadcasts', 'broadcasting'],
    'burst': ['burst', 'bursts', 'bursting'],
    'cast': ['cast', 'casts', 'casting'],
    'cling': ['cling', 'clings', 'clung', 'clinging'],
    'fling': ['fling', 'flings', 'flung', 'flinging'],
    'forecast': ['forecast', 'forecasts', 'forecasting'],
    'foresee': ['foresee', 'foresees', 'foresaw', 'foreseen', 'foreseeing'],
    'forgo': ['forgo', 'forgoes', 'forwent', 'forgone', 'forgoing'],
    // Irregular comparatives & plurals
    'good': ['good', 'better', 'best'],
    'well': ['well', 'better', 'best'],
    'bad': ['bad', 'worse', 'worst'],
    'far': ['far', 'farther', 'further', 'farthest', 'furthest'],
    'child': ['child', 'children'],
    'foot': ['foot', 'feet'],
    'tooth': ['tooth', 'teeth'],
    'man': ['man', 'men'],
    'woman': ['woman', 'women'],
    'person': ['person', 'people', 'persons'],
    'mouse': ['mouse', 'mice'],
    'goose': ['goose', 'geese'],
    'leaf': ['leaf', 'leaves'],
    'life': ['life', 'lives'],
    'knife': ['knife', 'knives'],
    'wife': ['wife', 'wives'],
    'half': ['half', 'halves'],
    'wolf': ['wolf', 'wolves'],
    'shelf': ['shelf', 'shelves'],
    'self': ['self', 'selves'],
  };

  /// Returns true if a token represents a dictionary placeholder such as
  /// "somebody/something", "sb/sth", "one's", "oneself", etc.
  static bool _isPlaceholderToken(String token) {
    final normalized = token
        .toLowerCase()
        .replaceAll('’', "'")
        .replaceAll(_outerPunctRegex, '');
    if (normalized.isEmpty) return false;
    if (_placeholderSingles.contains(normalized)) return true;
    if (normalized.contains('/')) {
      final parts = normalized.split('/');
      if (parts.isNotEmpty &&
          parts.every((p) => _placeholderSingles.contains(p.trim()))) {
        return true;
      }
    }
    return false;
  }

  /// Cleans dictionary placeholders and parenthetical optional hints from an
  /// entry (e.g. "take a poke at somebody/something" -> "take a poke at").
  static String cleanEntry(String rawEntry) {
    return _parseEntry(rawEntry).cleanedText;
  }

  static _ParsedEntry _parseEntry(String rawEntry) {
    final withoutParens = rawEntry
        .replaceAll(_parentheticalRegex, ' ')
        .replaceAll('’', "'")
        .replaceAll(_whitespaceRegex, ' ')
        .trim();

    if (withoutParens.isEmpty) {
      return const _ParsedEntry(segments: [], cleanedText: '');
    }

    final rawTokens = withoutParens.split(' ');
    final List<List<String>> segments = [];
    List<String> current = [];

    for (final rawTok in rawTokens) {
      final cleanedTok = rawTok.replaceAll(_outerPunctRegex, '');
      if (cleanedTok.isEmpty) continue;

      if (_isPlaceholderToken(cleanedTok)) {
        if (current.isNotEmpty) {
          segments.add(current);
          current = [];
        }
        continue;
      }

      current.add(cleanedTok);
    }

    if (current.isNotEmpty) {
      segments.add(current);
    }

    final cleanedText = segments.expand((s) => s).join(' ').trim();
    return _ParsedEntry(segments: segments, cleanedText: cleanedText);
  }

  static bool _isVowel(String ch) => _vowels.contains(ch.toLowerCase());

  static String _singleWordPattern(String rawWord) {
    final word = rawWord.toLowerCase();
    if (word.isEmpty) return '';

    final irregular = _irregularForms[word];
    if (irregular != null) {
      final escaped = irregular.map(RegExp.escape).join('|');
      return '(?:$escaped)';
    }

    if (_functionWords.contains(word) || word.length < 3) {
      return RegExp.escape(word);
    }

    // Only apply morphological inflection to pure ASCII letter words.
    if (!RegExp(r'^[a-z]+$').hasMatch(word)) {
      return RegExp.escape(word);
    }

    final Set<String> variants = {
      RegExp.escape(word),
    };

    // Standard suffixes
    final escaped = RegExp.escape(word);
    if (word.length >= 4) {
      variants.add('$escaped(?:s|es|d|ed|ing|er|est|ly|ment|ness)');
    } else {
      variants.add('$escaped(?:s|es|d|ed|ing|er|est)');
    }

    final len = word.length;
    final last = word[len - 1];
    final prev = word[len - 2];

    // Silent -e drop (poke -> poking, poked, pokes, poker)
    if (word.endsWith('ie') && len >= 3) {
      final stem = RegExp.escape(word.substring(0, len - 2));
      variants.add('${stem}ying');
    } else if (word.endsWith('e') && len >= 3) {
      final stem = RegExp.escape(word.substring(0, len - 1));
      variants.add('$stem(?:ing|ed|er|est|es|s|d)');
    }

    // Consonant + y -> ies, ied, ier, iest, ily, iness
    if (word.endsWith('y') && len >= 3 && !_isVowel(prev)) {
      final stem = RegExp.escape(word.substring(0, len - 1));
      variants.add('${stem}i(?:es|ed|er|est|ly|ness)');
    }

    // -ic -> -icked, -icking, -icker (panic -> panicked, panicking)
    if (word.endsWith('ic') && len >= 4) {
      variants.add('${escaped}k(?:ed|ing|er)');
    }

    // CVC final consonant doubling (stop -> stopped, stopping, stopper)
    if (len >= 3 &&
        !_isVowel(last) &&
        last != 'w' &&
        last != 'x' &&
        last != 'y' &&
        _isVowel(prev) &&
        !_isVowel(word[len - 3])) {
      final dbl = RegExp.escape(last);
      variants.add('$escaped$dbl(?:ed|ing|er|est)');
    }

    return '(?:${variants.join('|')})';
  }

  static String _tokenPattern(String rawToken) {
    final token = rawToken.toLowerCase().replaceAll('’', "'");

    // Slash alternatives (e.g. "be/get", "burnt/burned", "color/colour")
    if (token.contains('/')) {
      final parts = token
          .split('/')
          .map((p) => p.trim())
          .where((p) => p.isNotEmpty)
          .toList();
      if (parts.length > 1) {
        return '(?:${parts.map(_tokenPattern).join('|')})';
      }
      if (parts.length == 1) {
        return _tokenPattern(parts.first);
      }
    }

    // Hyphenated tokens (e.g. "well-known" matches "well-known" or "well known")
    if (token.contains('-')) {
      final parts = token.split('-').where((p) => p.isNotEmpty).toList();
      if (parts.length > 1) {
        final built = <String>[];
        for (int i = 0; i < parts.length; i++) {
          if (i == parts.length - 1) {
            built.add(_singleWordPattern(parts[i]));
          } else {
            built.add(RegExp.escape(parts[i]));
          }
        }
        return built.join(r'[-\s]+');
      }
    }

    return _singleWordPattern(token);
  }

  static String _segmentPattern(List<String> tokens) {
    return tokens.map(_tokenPattern).join(r'[\s-]+');
  }

  /// Attempts to mask [targetWord] inside [text] across three passes:
  /// 1. Contiguous phrase / inflected single-word match.
  /// 2. Explicit placeholder gap (e.g. "take somebody/something in" -> "_______ the dog _______").
  /// 3. Implicit separable phrasal verb (e.g. "give up" -> "_______ the habit _______").
  static MaskResult mask(
    String text,
    String targetWord, {
    String blank = '_______',
  }) {
    if (text.trim().isEmpty || targetWord.trim().isEmpty) {
      return MaskResult(text, false);
    }

    final parsed = _parseEntry(targetWord);
    final allTokens = parsed.allTokens;
    if (allTokens.isEmpty) {
      return MaskResult(text, false);
    }

    // Pass 1: Contiguous match across all cleaned tokens.
    final contiguousBody = _segmentPattern(allTokens);
    final contiguousRegex = RegExp(
      r'\b' + contiguousBody + r'\b',
      caseSensitive: false,
    );
    if (contiguousRegex.hasMatch(text)) {
      return MaskResult(text.replaceAll(contiguousRegex, blank), true);
    }

    // Pass 2: Explicit internal placeholder gap (blank each segment separately).
    if (parsed.hasInternalGap) {
      final segPatterns = parsed.segments
          .map((seg) => r'(\b' + _segmentPattern(seg) + r'\b)')
          .toList();
      final gapBuffer = StringBuffer(segPatterns.first);
      for (int i = 1; i < segPatterns.length; i++) {
        // Capture 1..5 intervening words (allowing commas/apostrophes/hyphens)
        gapBuffer.write(r"(\s+(?:[\w'’-]+[\s,]+){0,4}[\w'’-]+\s+)");
        gapBuffer.write(segPatterns[i]);
      }
      final gapRegex = RegExp(gapBuffer.toString(), caseSensitive: false);
      if (gapRegex.hasMatch(text)) {
        final replaced = text.replaceAllMapped(gapRegex, (m) {
          final out = StringBuffer();
          for (int g = 1; g <= m.groupCount; g++) {
            final part = m.group(g) ?? '';
            if (g.isOdd) {
              out.write(blank);
            } else {
              out.write(part);
            }
          }
          return out.toString();
        });
        return MaskResult(replaced, true);
      }
    }

    // Pass 3: Implicit separable phrasal verb (2-3 word single-segment entry).
    if (!parsed.hasInternalGap &&
        (allTokens.length == 2 || allTokens.length == 3)) {
      final verbPattern = _segmentPattern([allTokens.first]);
      final particlePattern = _segmentPattern(allTokens.sublist(1));
      final sepRegex = RegExp(
        r'(\b' +
            verbPattern +
            r"\b)(\s+(?:[\w'’-]+[\s,]+){0,3}[\w'’-]+\s+)(\b" +
            particlePattern +
            r'\b)',
        caseSensitive: false,
      );
      if (sepRegex.hasMatch(text)) {
        final replaced = text.replaceAllMapped(
          sepRegex,
          (m) => '$blank${m.group(2) ?? ' '}$blank',
        );
        return MaskResult(replaced, true);
      }
    }

    return MaskResult(text, false);
  }

  /// Convenience helper checking whether [targetWord] can be blanked in [text].
  static bool canMask(String text, String targetWord) {
    return mask(text, targetWord).didMask;
  }
}
