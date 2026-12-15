import 'dart:convert';

import 'package:absorb/services/dictionary_service.dart';
import 'package:absorb/services/known_words.dart';
import 'package:absorb/services/learning_controller.dart';
import 'package:absorb/services/sentence_translator.dart';
import 'package:absorb/services/transcript_line_store.dart';
import 'package:absorb/services/vocab_store.dart';
import 'package:absorb/widgets/lyrics_overlay.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('word under a tap', () {
    const text = '¿Qué dijo Harry? No lo sé.';
    test('finds the word the offset is inside', () {
      expect(wordAtOffset(text, 0), '¿Qué');
      expect(wordAtOffset(text, 6), 'dijo');
      expect(wordAtOffset(text, 12), 'Harry?');
    });
    test('the end of a word still counts as that word', () {
      expect(wordAtOffset(text, 4), '¿Qué');
      expect(wordAtOffset(text, text.length), 'sé.');
    });
    test('nothing outside the text', () {
      expect(wordAtOffset(text, -1), isNull);
      expect(wordAtOffset(text, text.length + 1), isNull);
      expect(wordAtOffset('a  b', 2), isNull);
    });
  });

  group('cleanWord', () {
    test('strips Spanish and quote punctuation, keeps letters', () {
      expect(DictionaryService.cleanWord('¿Qué'), 'Qué');
      expect(DictionaryService.cleanWord('«Harry»,'), 'Harry');
      expect(DictionaryService.cleanWord('¡Expelliarmus!'), 'Expelliarmus');
      expect(DictionaryService.cleanWord('—dijo—'), 'dijo');
    });
    test('keeps inner apostrophes and hyphens', () {
      expect(DictionaryService.cleanWord("O'Neill."), "O'Neill");
      expect(DictionaryService.cleanWord('franco-español,'), 'franco-español');
    });
    test('punctuation alone is nothing', () {
      expect(DictionaryService.cleanWord('...'), '');
    });
  });

  group('translation services', () {
    test('MyMemory request names the language pair and the email', () {
      final uri = SentenceTranslator.myMemoryUri('Hola', 'es', 'en', email: 'a@b.c');
      expect(uri.host, 'api.mymemory.translated.net');
      expect(uri.queryParameters['langpair'], 'es|en');
      expect(uri.queryParameters['q'], 'Hola');
      expect(uri.queryParameters['de'], 'a@b.c');
    });
    test('MyMemory query is cut to 500 bytes at a word', () {
      final long = List.filled(200, 'mañana').join(' ');
      final q = SentenceTranslator.myMemoryUri(long, 'es', 'en').queryParameters['q']!;
      expect(utf8.encode(q).length, lessThanOrEqualTo(500));
      expect(q.endsWith('mañana'), isTrue);
    });
    test('MyMemory answers and limits', () {
      expect(
          SentenceTranslator.parseMyMemory(200,
              '{"responseData":{"translatedText":"What did Harry say?"},"responseStatus":200}'),
          'What did Harry say?');
      expect(
          () => SentenceTranslator.parseMyMemory(200,
              '{"responseData":{"translatedText":"MYMEMORY WARNING: YOU USED ALL AVAILABLE FREE TRANSLATIONS"},"responseStatus":429}'),
          throwsA(isA<TranslationFailure>().having((e) => e.code, 'code', 'quota')));
    });
    test('LibreTranslate request', () {
      final r = SentenceTranslator.libreRequest('translate.example.com/', 'Hola', 'es', 'en',
          apiKey: 'k');
      expect(r.uri.toString(), 'https://translate.example.com/translate');
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      expect(body['source'], 'es');
      expect(body['api_key'], 'k');
      expect(SentenceTranslator.parseLibre(200, '{"translatedText":"Hello"}'), 'Hello');
    });
    test('DeepL request picks the free host and an English variant', () {
      final r = SentenceTranslator.deeplRequest('abc:fx', 'Hola', 'es', 'en');
      expect(r.uri.host, 'api-free.deepl.com');
      expect(r.headers['Authorization'], 'DeepL-Auth-Key abc:fx');
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      expect(body['target_lang'], 'EN-US');
      expect(body['source_lang'], 'ES');
      expect(SentenceTranslator.deeplRequest('abc', 'Hola', 'es', 'en').uri.host,
          'api.deepl.com');
      expect(
          SentenceTranslator.parseDeepl(
              200, '{"translations":[{"text":"Hello","detected_source_language":"ES"}]}'),
          'Hello');
      expect(() => SentenceTranslator.parseDeepl(456, ''),
          throwsA(isA<TranslationFailure>().having((e) => e.code, 'code', 'quota')));
    });
    test('target language: setting, else device, never the source itself', () {
      expect(SentenceTranslator.targetFor('es', setting: 'fr', device: 'en'), 'fr');
      expect(SentenceTranslator.targetFor('es', setting: '', device: 'de'), 'de');
      expect(SentenceTranslator.targetFor('es', setting: '', device: 'es'), 'en');
      expect(SentenceTranslator.targetFor('en', setting: '', device: 'en'), 'es');
    });
  });

  group('sentence replay', () {
    const prev = TranscriptLine(10, 14, 'Uno dos.', wordStarts: [10, 12]);
    const cur = TranscriptLine(15, 20, 'Tres cuatro cinco.', wordStarts: [15, 16, 18]);
    test('replays the current sentence once it is under way', () {
      expect(LearningController.replayTarget(cur, prev, 17), same(cur));
    });
    test('just after a sentence starts, goes back to the one before', () {
      expect(LearningController.replayTarget(cur, prev, 15.5), same(prev));
      expect(LearningController.replayTarget(cur, null, 15.5), same(cur));
    });
    test('a sentence ends a beat after its last word', () {
      expect(LearningController.lineEnd(cur), closeTo(18.6, 1e-9));
      expect(LearningController.lineEnd(const TranscriptLine(0, 3, 'x')), closeTo(3.1, 1e-9));
    });
  });

  group('vocabulary', () {
    final entry = VocabEntry(
      id: 'a1',
      word: 'varita',
      sentence: 'Sacó su varita\tmágica.',
      translation: 'He took out his magic wand.',
      definition: 'wand',
      language: 'es',
      itemId: 'item',
      bookTitle: 'Harry Potter y la piedra filosofal',
      start: 12.5,
      end: 15,
      added: DateTime.utc(2026, 12, 15),
    );
    test('round trips through JSON', () {
      final back = VocabEntry.fromJson(
          jsonDecode(jsonEncode(entry.toJson())) as Map<String, dynamic>);
      expect(back.word, 'varita');
      expect(back.start, 12.5);
      expect(back.language, 'es');
      expect(back.added, entry.added.toLocal());
    });
    test('Anki export: headers, bold word, sound, no stray tabs', () {
      final tsv = VocabStore.ankiTsv([entry], sounds: {'a1': 'absorb_a1.m4a'});
      final lines = tsv.trim().split('\n');
      expect(lines.first, '#separator:tab');
      expect(lines.any((l) => l.startsWith('#columns:')), isTrue);
      final cells = lines.last.split('\t');
      expect(cells, hasLength(7));
      expect(cells[0], 'varita');
      expect(cells[1], 'Sacó su <b>varita</b> mágica.');
      expect(cells[4], '[sound:absorb_a1.m4a]');
      expect(cells[6], 'absorb es');
    });
  });

  group('shadowing', () {
    test('the pause is about as long as the sentence, within limits', () {
      const short = TranscriptLine(0, 1, 'Sí.', wordStarts: [0]);
      expect(LearningController.shadowGap(short), const Duration(seconds: 2));
      const mid = TranscriptLine(10, 14, 'Uno dos tres.', wordStarts: [10, 11, 13]);
      // spoken 3.6s -> 3.6 * 1.3 + 0.8
      expect(LearningController.shadowGap(mid).inMilliseconds, 5480);
      // faster playback, shorter sentence in real time
      expect(LearningController.shadowGap(mid, speed: 2).inMilliseconds, 3140);
      const long = TranscriptLine(0, 40, 'x', wordStarts: [0, 30]);
      expect(LearningController.shadowGap(long), const Duration(seconds: 15));
    });
  });

  group('known words', () {
    test('normalizes the way the transcript shows words', () {
      expect(KnownWords.normalize('¿Qué'), 'qué');
      expect(KnownWords.countable(KnownWords.normalize('1997,')), isFalse);
      expect(KnownWords.countable('harry'), isTrue);
    });
    test('comprehension counts every occurrence, ranks unknowns by frequency', () {
      const lines = [
        TranscriptLine(0, 3, '—¿Qué dijo Harry?'),
        TranscriptLine(3, 6, 'Harry dijo que sí, que sí.'),
        TranscriptLine(6, 9, 'ignorado', approx: true),
      ];
      final known = {'que', 'sí'};
      final c = Comprehension.of(lines, known.contains);
      expect(c.words, 9);
      expect(c.known, 4);
      expect(c.ratio, closeTo(4 / 9, 1e-9));
      expect(c.unknown.take(2).toSet(), {'dijo', 'harry'});
      expect(c.unknown, contains('qué'));
      expect(c.unknown, isNot(contains('ignorado')));
    });
  });
}
