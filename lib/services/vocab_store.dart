import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'clip_export_service.dart';
import 'api_service.dart';

/// A word saved from the live transcript, with the sentence it was heard in
/// and where in the book that sentence is.
class VocabEntry {
  final String id;
  final String word;
  final String sentence;
  final String? translation;
  /// The first definition the dictionary gave, if it found one.
  final String? definition;
  final String? language;
  final String itemId;
  final String? episodeId;
  final String? bookTitle;
  /// The sentence's start and end, in the item's own seconds.
  final double start;
  final double end;
  final DateTime added;

  const VocabEntry({
    required this.id,
    required this.word,
    required this.sentence,
    this.translation,
    this.definition,
    this.language,
    required this.itemId,
    this.episodeId,
    this.bookTitle,
    required this.start,
    required this.end,
    required this.added,
  });

  VocabEntry copyWith({String? translation, String? definition}) => VocabEntry(
        id: id,
        word: word,
        sentence: sentence,
        translation: translation ?? this.translation,
        definition: definition ?? this.definition,
        language: language,
        itemId: itemId,
        episodeId: episodeId,
        bookTitle: bookTitle,
        start: start,
        end: end,
        added: added,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'w': word,
        's': sentence,
        if (translation != null) 'tr': translation,
        if (definition != null) 'd': definition,
        if (language != null) 'l': language,
        'i': itemId,
        if (episodeId != null) 'ep': episodeId,
        if (bookTitle != null) 'b': bookTitle,
        'st': start,
        'en': end,
        'a': added.millisecondsSinceEpoch,
      };

  factory VocabEntry.fromJson(Map<String, dynamic> j) => VocabEntry(
        id: j['id'] as String,
        word: j['w'] as String? ?? '',
        sentence: j['s'] as String? ?? '',
        translation: j['tr'] as String?,
        definition: j['d'] as String?,
        language: j['l'] as String?,
        itemId: j['i'] as String? ?? '',
        episodeId: j['ep'] as String?,
        bookTitle: j['b'] as String?,
        start: (j['st'] as num?)?.toDouble() ?? 0,
        end: (j['en'] as num?)?.toDouble() ?? 0,
        added: DateTime.fromMillisecondsSinceEpoch((j['a'] as num?)?.toInt() ?? 0),
      );
}

/// The learner's saved words, newest first, kept in one JSON file.
class VocabStore extends ChangeNotifier {
  VocabStore._();
  static final VocabStore instance = VocabStore._();

  List<VocabEntry> _entries = [];
  bool _loaded = false;

  List<VocabEntry> get entries => List.unmodifiable(_entries);

  Set<String>? _words;

  /// Whether [normalized] (lowercase, no punctuation) is a saved word.
  bool hasWord(String normalized) => (_words ??= {
        for (final e in _entries) e.word.toLowerCase(),
      }).contains(normalized);

  @override
  void notifyListeners() {
    _words = null;
    super.notifyListeners();
  }

  Future<File?> _file() async {
    if (kIsWeb) return null;
    final base = await getApplicationSupportDirectory();
    return File('${base.path}/vocab.json');
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = await _file();
      if (f != null && await f.exists()) {
        final list = jsonDecode(await f.readAsString()) as List<dynamic>;
        _entries = [
          for (final e in list.whereType<Map<String, dynamic>>())
            VocabEntry.fromJson(e),
        ];
      }
    } catch (e) {
      debugPrint('[Vocab] load failed: $e');
    }
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final f = await _file();
      await f?.writeAsString(jsonEncode([for (final e in _entries) e.toJson()]));
    } catch (e) {
      debugPrint('[Vocab] save failed: $e');
    }
  }

  /// The saved entry for [word] in the sentence starting at [start], if any.
  VocabEntry? find(String itemId, double start, String word) {
    final w = word.toLowerCase();
    for (final e in _entries) {
      if (e.itemId == itemId && e.start == start && e.word.toLowerCase() == w) {
        return e;
      }
    }
    return null;
  }

  Future<VocabEntry> add(VocabEntry entry) async {
    await ensureLoaded();
    final existing = find(entry.itemId, entry.start, entry.word);
    if (existing != null) return existing;
    _entries = [entry, ..._entries];
    notifyListeners();
    await _save();
    return entry;
  }

  Future<void> update(VocabEntry entry) async {
    final i = _entries.indexWhere((e) => e.id == entry.id);
    if (i < 0) return;
    _entries = [..._entries]..[i] = entry;
    notifyListeners();
    await _save();
  }

  Future<void> remove(String id) async {
    _entries = _entries.where((e) => e.id != id).toList();
    notifyListeners();
    await _save();
  }

  /// [entries] as an Anki text import: tab separated, with the header lines
  /// Anki 2.1.54+ reads to set the separator and columns. [sounds] maps an
  /// entry id to the file name of its audio clip.
  @visibleForTesting
  static String ankiTsv(List<VocabEntry> entries,
      {Map<String, String> sounds = const {}}) {
    String cell(String? s) => (s ?? '')
        .replaceAll('\t', ' ')
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .trim();
    String bold(String sentence, String word) {
      if (word.isEmpty) return cell(sentence);
      final re = RegExp(
          '(?<![\\p{L}\\p{N}])(${RegExp.escape(word)})(?![\\p{L}\\p{N}])',
          caseSensitive: false,
          unicode: true);
      return cell(sentence).replaceFirstMapped(re, (m) => '<b>${m[1]}</b>');
    }

    final b = StringBuffer()
      ..writeln('#separator:tab')
      ..writeln('#html:true')
      ..writeln('#tags column:7')
      ..writeln('#columns:Word\tSentence\tMeaning\tTranslation\tAudio\tSource\tTags');
    for (final e in entries) {
      final sound = sounds[e.id];
      final tags = [
        'absorb',
        if (e.language != null) e.language!,
      ].join(' ');
      b.writeln([
        cell(e.word),
        bold(e.sentence, e.word),
        cell(e.definition),
        cell(e.translation),
        sound == null ? '' : '[sound:$sound]',
        cell(e.bookTitle),
        tags,
      ].join('\t'));
    }
    return b.toString();
  }

  static const ankiReadme = '''Absorb vocabulary export

absorb_vocab.txt  - the cards: word, sentence, meaning, translation, audio, book
media/            - the sentence audio clips the cards play

To import into Anki on a computer:
1. Copy every file in media/ into Anki's collection.media folder
   (Anki: Tools > Check Media > View Files shows where it is).
2. File > Import, pick absorb_vocab.txt. The columns and tags are set up
   already; choose a note type with at least 5 fields, or map Audio onto a
   field on the back of your cards.

AnkiDroid: copy media/ into AnkiDroid/collection.media, then import the txt.
''';

  /// Writes a zip of the Anki import and the sentences' audio clips to the
  /// temp folder and returns its path. Clips that can't be cut (a podcast
  /// episode, a streamed book on iOS, no server) are left out; the cards
  /// still import, just without sound. [onProgress] gets done/total.
  Future<String> exportAnkiZip({
    List<VocabEntry>? only,
    ApiService? api,
    bool withAudio = true,
    void Function(int done, int total)? onProgress,
  }) async {
    final list = only ?? _entries;
    final archive = Archive();
    final sounds = <String, String>{};
    if (withAudio) {
      var done = 0;
      for (final e in list) {
        onProgress?.call(done++, list.length);
        if (e.episodeId != null || e.end <= e.start) continue;
        try {
          final len = (e.end - e.start + 0.4).clamp(1.0, 25.0);
          final res = await ClipExportService().exportClip(
            itemId: e.itemId,
            startSeconds: (e.start - 0.15).clamp(0.0, double.infinity),
            requestedDuration: len,
            api: api,
          );
          final f = File(res.tempPath);
          final name = 'absorb_${e.id}.m4a';
          archive.addFile(ArchiveFile('media/$name', await f.length(),
              await f.readAsBytes()));
          sounds[e.id] = name;
          await f.delete().catchError((_) => f);
        } catch (err) {
          debugPrint('[Vocab] no clip for "${e.word}": $err');
        }
      }
      onProgress?.call(list.length, list.length);
    }
    final tsv = utf8.encode(ankiTsv(list, sounds: sounds));
    archive.addFile(ArchiveFile('absorb_vocab.txt', tsv.length, tsv));
    final readme = utf8.encode(ankiReadme);
    archive.addFile(ArchiveFile('README.txt', readme.length, readme));
    final bytes = ZipEncoder().encode(archive);
    final tmp = await getTemporaryDirectory();
    final stamp = DateTime.now().toIso8601String().substring(0, 10);
    final out = File('${tmp.path}/absorb_vocab_$stamp.zip');
    await out.writeAsBytes(bytes);
    return out.path;
  }
}
