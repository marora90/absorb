import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'dictionary_service.dart';
import 'transcript_line_store.dart';
import 'vocab_store.dart';

/// How well a word is known, for colouring the transcript.
enum WordStatus { known, learning, unknown }

/// The words the learner has marked as known, per language. Words in the
/// vocabulary list count as "learning"; everything else is unknown until it
/// is marked. Kept in one JSON file.
class KnownWords extends ChangeNotifier {
  KnownWords._();
  static final KnownWords instance = KnownWords._();

  final Map<String, Set<String>> _known = {};
  bool _loaded = false;

  /// Bumped on every change, so callers can tell when cached sums are stale.
  int version = 0;

  /// The form a word is compared in: punctuation off, lowercase.
  static String normalize(String raw) =>
      DictionaryService.cleanWord(raw).toLowerCase();

  /// Numbers and stray symbols aren't words to learn.
  static bool countable(String normalized) =>
      normalized.isNotEmpty && RegExp(r'\p{L}', unicode: true).hasMatch(normalized);

  static String _lang(String? language) =>
      (language == null || language.isEmpty) ? 'xx' : language;

  Future<File?> _file() async {
    if (kIsWeb) return null;
    final base = await getApplicationSupportDirectory();
    return File('${base.path}/known_words.json');
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = await _file();
      if (f != null && await f.exists()) {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        j.forEach((lang, words) {
          if (words is List) _known[lang] = words.whereType<String>().toSet();
        });
      }
    } catch (e) {
      debugPrint('[KnownWords] load failed: $e');
    }
    version++;
    notifyListeners();
  }

  Future<void> _save() async {
    version++;
    notifyListeners();
    try {
      final f = await _file();
      await f?.writeAsString(jsonEncode(
          {for (final e in _known.entries) e.key: e.value.toList()..sort()}));
    } catch (e) {
      debugPrint('[KnownWords] save failed: $e');
    }
  }

  /// Known, saved to the vocabulary (learning), or neither.
  WordStatus statusOf(String? language, String word) {
    final w = normalize(word);
    if (!countable(w)) return WordStatus.known;
    if (_known[_lang(language)]?.contains(w) ?? false) return WordStatus.known;
    if (VocabStore.instance.hasWord(w)) return WordStatus.learning;
    return WordStatus.unknown;
  }

  bool isKnown(String? language, String word) =>
      _known[_lang(language)]?.contains(normalize(word)) ?? false;

  int count(String? language) => _known[_lang(language)]?.length ?? 0;

  Future<void> setKnown(String? language, String word, bool known) async {
    final w = normalize(word);
    if (!countable(w)) return;
    final set = _known.putIfAbsent(_lang(language), () => <String>{});
    if (known ? !set.add(w) : !set.remove(w)) return;
    await _save();
  }

  /// Marks every countable word in [words] known, apart from [except].
  /// Returns the ones that weren't known before, so the change can be undone.
  Future<List<String>> markAll(String? language, Iterable<String> words,
      {Set<String> except = const {}}) async {
    final set = _known.putIfAbsent(_lang(language), () => <String>{});
    final added = <String>[];
    for (final raw in words) {
      final w = normalize(raw);
      if (!countable(w) || except.contains(w)) continue;
      if (set.add(w)) added.add(w);
    }
    if (added.isNotEmpty) await _save();
    return added;
  }

  Future<void> unmarkAll(String? language, Iterable<String> words) async {
    final set = _known[_lang(language)];
    if (set == null) return;
    var changed = false;
    for (final w in words) {
      changed = set.remove(normalize(w)) || changed;
    }
    if (changed) await _save();
  }
}

/// How much of a stretch of transcript is made of known words.
class Comprehension {
  final int words;
  final int known;
  /// Distinct words not known yet, most frequent first.
  final List<String> unknown;
  const Comprehension(this.words, this.known, this.unknown);

  double get ratio => words == 0 ? 0 : known / words;

  /// Counts [lines]' words with [isKnown]. Repeats count every time, the way
  /// reading does: knowing "que" covers a lot of a Spanish page.
  static Comprehension of(
      Iterable<TranscriptLine> lines, bool Function(String normalized) isKnown) {
    var words = 0, known = 0;
    final misses = <String, int>{};
    for (final l in lines) {
      if (l.approx) continue;
      for (final raw in l.words) {
        final w = KnownWords.normalize(raw);
        if (!KnownWords.countable(w)) continue;
        words++;
        if (isKnown(w)) {
          known++;
        } else {
          misses[w] = (misses[w] ?? 0) + 1;
        }
      }
    }
    final unknown = misses.keys.toList()
      ..sort((a, b) => misses[b]!.compareTo(misses[a]!));
    return Comprehension(words, known, unknown);
  }
}
