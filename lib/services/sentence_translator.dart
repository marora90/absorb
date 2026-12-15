import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'learning_settings.dart';

class TranslationFailure implements Exception {
  /// 'no_source' (the book's language is unknown), 'not_configured' (the
  /// chosen service needs an address or key), 'quota', or 'network'.
  final String code;
  final String? detail;
  const TranslationFailure(this.code, [this.detail]);
  @override
  String toString() => 'TranslationFailure($code${detail == null ? '' : ': $detail'})';
}

/// Translates transcript sentences for the learning tools, through the
/// service picked in [LearningSettings]. Every answer is kept on disk by
/// language pair and text, so a sentence is translated once ever, however
/// often it is replayed or revealed.
class SentenceTranslator {
  SentenceTranslator._();
  static final SentenceTranslator instance = SentenceTranslator._();

  @visibleForTesting
  static http.Client client = http.Client();

  final Map<String, Map<String, String>> _cache = {};
  final Map<String, Future<String>> _inFlight = {};
  final Set<String> _dirty = {};
  bool _flushQueued = false;

  /// The language to translate into: the setting, else the device language.
  /// A device in the book's own language gets English, since translating
  /// Spanish into Spanish helps nobody.
  static String targetFor(String source, {String? setting, String? device}) {
    final chosen = (setting ?? LearningSettings.instance.targetLang).trim();
    if (chosen.isNotEmpty) return chosen;
    final dev = (device ?? PlatformDispatcher.instance.locale.languageCode)
        .toLowerCase();
    if (dev.isEmpty || dev == source) return source == 'en' ? 'es' : 'en';
    return dev;
  }

  Future<String> translate(String text,
      {required String? source, String? target}) async {
    final clean = text.trim();
    if (clean.isEmpty) return '';
    final s = LearningSettings.instance;
    await s.ensureLoaded();
    final from = (source ?? '').isNotEmpty ? source! : s.sourceLang;
    // DeepL and LibreTranslate detect the language; MyMemory needs it named.
    if (from.isEmpty && s.provider == TranslationProvider.myMemory) {
      throw const TranslationFailure('no_source');
    }
    final to = target ?? targetFor(from);
    final pair = '${from.isEmpty ? 'auto' : from}-$to';
    final cache = await _load(pair);
    final hit = cache[clean];
    if (hit != null) return hit;
    final key = '$pair|$clean';
    final pending = _inFlight[key];
    if (pending != null) return pending;
    final future = _fetch(clean, from, to, s).then((out) {
      cache[clean] = out;
      _markDirty(pair);
      return out;
    }).whenComplete(() => _inFlight.remove(key));
    _inFlight[key] = future;
    return future;
  }

  /// A finished translation already on hand, without asking any service.
  String? cached(String text, {required String? source, String? target}) {
    final s = LearningSettings.instance;
    final from = (source ?? '').isNotEmpty ? source! : s.sourceLang;
    final to = target ?? targetFor(from);
    return _cache['${from.isEmpty ? 'auto' : from}-$to']?[text.trim()];
  }

  Future<String> _fetch(
      String text, String from, String to, LearningSettings s) async {
    final http.Response resp;
    try {
      switch (s.provider) {
        case TranslationProvider.myMemory:
          resp = await client
              .get(myMemoryUri(text, from, to, email: s.myMemoryEmail))
              .timeout(const Duration(seconds: 10));
          return parseMyMemory(resp.statusCode, resp.body);
        case TranslationProvider.libreTranslate:
          if (s.libreUrl.isEmpty) throw const TranslationFailure('not_configured');
          final req = libreRequest(s.libreUrl, text, from, to, apiKey: s.libreKey);
          resp = await client
              .post(req.uri, headers: req.headers, body: req.body)
              .timeout(const Duration(seconds: 15));
          return parseLibre(resp.statusCode, resp.body);
        case TranslationProvider.deepL:
          if (s.deeplKey.isEmpty) throw const TranslationFailure('not_configured');
          final req = deeplRequest(s.deeplKey, text, from, to);
          resp = await client
              .post(req.uri, headers: req.headers, body: req.body)
              .timeout(const Duration(seconds: 15));
          return parseDeepl(resp.statusCode, resp.body);
      }
    } on TranslationFailure {
      rethrow;
    } catch (e) {
      debugPrint('[Translate] ${s.provider.name} failed: $e');
      throw TranslationFailure('network', '$e');
    }
  }

  // Requests and answers, kept pure so they can be tested without a network.

  @visibleForTesting
  static Uri myMemoryUri(String text, String from, String to, {String email = ''}) {
    // MyMemory caps a query at 500 bytes; a longer line is cut at a word.
    var q = text;
    while (utf8.encode(q).length > 500) {
      final cut = q.lastIndexOf(' ', q.length - 2);
      q = cut > 0 ? q.substring(0, cut) : q.substring(0, q.length ~/ 2);
    }
    return Uri.https('api.mymemory.translated.net', '/get', {
      'q': q,
      'langpair': '$from|$to',
      if (email.isNotEmpty) 'de': email,
    });
  }

  @visibleForTesting
  static String parseMyMemory(int status, String body) {
    if (status == 429) throw const TranslationFailure('quota');
    if (status != 200) throw TranslationFailure('network', 'HTTP $status');
    final j = jsonDecode(body) as Map<String, dynamic>;
    final code = j['responseStatus'];
    final data = j['responseData'] as Map<String, dynamic>?;
    final out = (data?['translatedText'] as String?)?.trim() ?? '';
    if (code == 429 || '${j['quotaFinished']}' == 'true' ||
        out.startsWith('MYMEMORY WARNING')) {
      throw const TranslationFailure('quota');
    }
    if ((code != 200 && code != '200') || out.isEmpty) {
      throw TranslationFailure('network', '${j['responseDetails'] ?? code}');
    }
    return _unescape(out);
  }

  @visibleForTesting
  static ({Uri uri, Map<String, String> headers, String body}) libreRequest(
      String baseUrl, String text, String from, String to,
      {String apiKey = ''}) {
    var base = baseUrl.trim();
    if (!base.startsWith('http://') && !base.startsWith('https://')) {
      base = 'https://$base';
    }
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return (
      uri: Uri.parse('$base/translate'),
      headers: const {'Content-Type': 'application/json'},
      body: jsonEncode({
        'q': text,
        'source': from.isEmpty ? 'auto' : from,
        'target': to,
        'format': 'text',
        if (apiKey.isNotEmpty) 'api_key': apiKey,
      }),
    );
  }

  @visibleForTesting
  static String parseLibre(int status, String body) {
    if (status == 429) throw const TranslationFailure('quota');
    if (status == 400 || status == 403) {
      throw TranslationFailure('not_configured', body);
    }
    if (status != 200) throw TranslationFailure('network', 'HTTP $status');
    final out = ((jsonDecode(body) as Map<String, dynamic>)['translatedText']
            as String?)
        ?.trim();
    if (out == null || out.isEmpty) throw const TranslationFailure('network');
    return out;
  }

  @visibleForTesting
  static ({Uri uri, Map<String, String> headers, String body}) deeplRequest(
      String key, String text, String from, String to) {
    // Free-plan keys end in ":fx" and live on their own host.
    final host = key.endsWith(':fx') ? 'api-free.deepl.com' : 'api.deepl.com';
    return (
      uri: Uri.https(host, '/v2/translate'),
      headers: {
        'Authorization': 'DeepL-Auth-Key $key',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'text': [text],
        if (from.isNotEmpty) 'source_lang': from.toUpperCase(),
        'target_lang': deeplTarget(to),
      }),
    );
  }

  /// DeepL wants a regional variant for English and Portuguese targets.
  @visibleForTesting
  static String deeplTarget(String code) => switch (code.toLowerCase()) {
        'en' => 'EN-US',
        'pt' => 'PT-BR',
        'zh' => 'ZH-HANS',
        'no' => 'NB',
        final c => c.toUpperCase(),
      };

  @visibleForTesting
  static String parseDeepl(int status, String body) {
    if (status == 456 || status == 429) throw const TranslationFailure('quota');
    if (status == 403 || status == 401) {
      throw const TranslationFailure('not_configured');
    }
    if (status != 200) throw TranslationFailure('network', 'HTTP $status');
    final list = (jsonDecode(body) as Map<String, dynamic>)['translations']
        as List<dynamic>?;
    final out = list == null || list.isEmpty
        ? null
        : ((list.first as Map<String, dynamic>)['text'] as String?)?.trim();
    if (out == null || out.isEmpty) throw const TranslationFailure('network');
    return out;
  }

  static String _unescape(String s) => s
      .replaceAll('&#39;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll('&amp;', '&');

  // Disk cache: one small JSON file per language pair.

  Future<File?> _file(String pair) async {
    if (kIsWeb) return null;
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/learn_translations');
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}/$pair.json');
  }

  Future<Map<String, String>> _load(String pair) async {
    final have = _cache[pair];
    if (have != null) return have;
    final map = <String, String>{};
    try {
      final f = await _file(pair);
      if (f != null && await f.exists()) {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        j.forEach((k, v) {
          if (v is String) map[k] = v;
        });
      }
    } catch (e) {
      debugPrint('[Translate] cache read failed for $pair: $e');
    }
    return _cache[pair] = map;
  }

  void _markDirty(String pair) {
    _dirty.add(pair);
    if (_flushQueued) return;
    _flushQueued = true;
    Future.delayed(const Duration(seconds: 3), () async {
      _flushQueued = false;
      final pairs = _dirty.toList();
      _dirty.clear();
      for (final p in pairs) {
        try {
          final f = await _file(p);
          await f?.writeAsString(jsonEncode(_cache[p]));
        } catch (e) {
          debugPrint('[Translate] cache write failed for $p: $e');
        }
      }
    });
  }
}
