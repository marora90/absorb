import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where sentence translations come from.
enum TranslationProvider { myMemory, libreTranslate, deepL }

/// Settings for the language-learning tools on the live transcript: tapping
/// words, replaying sentences, the hidden translation line and the vocab list.
///
/// A [ChangeNotifier] so the transcript overlay picks changes up live while it
/// is on screen.
class LearningSettings extends ChangeNotifier {
  LearningSettings._();
  static final LearningSettings instance = LearningSettings._();

  static const _kEnabled = 'learnToolsEnabled';
  static const _kAlwaysTranslate = 'learnAlwaysTranslate';
  static const _kProvider = 'learnTranslateProvider';
  static const _kLibreUrl = 'learnLibreUrl';
  static const _kLibreKey = 'learnLibreKey';
  static const _kDeeplKey = 'learnDeeplKey';
  static const _kMyMemoryEmail = 'learnMyMemoryEmail';
  static const _kSourceLang = 'learnSourceLang';
  static const _kTargetLang = 'learnTargetLang';
  static const _kPauseOnLookup = 'learnPauseOnLookup';
  static const _kHighlightUnknown = 'learnHighlightUnknown';

  bool _loaded = false;

  /// The transcript's words can be tapped and the learning bar shows.
  bool enabled = false;

  /// Show each sentence's translation without tapping to reveal it.
  bool alwaysTranslate = false;

  /// Pause the book while a word's definition is open.
  bool pauseOnLookup = true;

  /// Underline the transcript's words that aren't marked known yet.
  bool highlightUnknown = true;

  TranslationProvider provider = TranslationProvider.myMemory;
  String libreUrl = '';
  String libreKey = '';
  String deeplKey = '';

  /// Optional email for MyMemory: it raises the free daily allowance from
  /// 5,000 to 50,000 characters.
  String myMemoryEmail = '';

  /// The language the books are narrated in, used when a book has no language
  /// tag and Whisper has not detected one yet. Empty: unknown.
  String sourceLang = '';

  /// The language to translate into. Empty: the device's language.
  String targetLang = '';

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    enabled = p.getBool(_kEnabled) ?? false;
    alwaysTranslate = p.getBool(_kAlwaysTranslate) ?? false;
    pauseOnLookup = p.getBool(_kPauseOnLookup) ?? true;
    highlightUnknown = p.getBool(_kHighlightUnknown) ?? true;
    provider = TranslationProvider.values.firstWhere(
        (v) => v.name == p.getString(_kProvider),
        orElse: () => TranslationProvider.myMemory);
    libreUrl = p.getString(_kLibreUrl) ?? '';
    libreKey = p.getString(_kLibreKey) ?? '';
    deeplKey = p.getString(_kDeeplKey) ?? '';
    myMemoryEmail = p.getString(_kMyMemoryEmail) ?? '';
    sourceLang = p.getString(_kSourceLang) ?? '';
    targetLang = p.getString(_kTargetLang) ?? '';
    _loaded = true;
    notifyListeners();
  }

  /// Loads once; later calls are free.
  Future<void> ensureLoaded() async {
    if (!_loaded) await load();
  }

  Future<void> setEnabled(bool v) => _setBool(_kEnabled, v, () => enabled = v);
  Future<void> setAlwaysTranslate(bool v) =>
      _setBool(_kAlwaysTranslate, v, () => alwaysTranslate = v);
  Future<void> setHighlightUnknown(bool v) =>
      _setBool(_kHighlightUnknown, v, () => highlightUnknown = v);
  Future<void> setPauseOnLookup(bool v) =>
      _setBool(_kPauseOnLookup, v, () => pauseOnLookup = v);

  Future<void> setProvider(TranslationProvider v) =>
      _setString(_kProvider, v.name, () => provider = v);
  Future<void> setLibreUrl(String v) =>
      _setString(_kLibreUrl, v.trim(), () => libreUrl = v.trim());
  Future<void> setLibreKey(String v) =>
      _setString(_kLibreKey, v.trim(), () => libreKey = v.trim());
  Future<void> setDeeplKey(String v) =>
      _setString(_kDeeplKey, v.trim(), () => deeplKey = v.trim());
  Future<void> setMyMemoryEmail(String v) =>
      _setString(_kMyMemoryEmail, v.trim(), () => myMemoryEmail = v.trim());
  Future<void> setSourceLang(String v) =>
      _setString(_kSourceLang, v, () => sourceLang = v);
  Future<void> setTargetLang(String v) =>
      _setString(_kTargetLang, v, () => targetLang = v);

  Future<void> _setBool(String key, bool v, VoidCallback apply) async {
    apply();
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    await p.setBool(key, v);
  }

  Future<void> _setString(String key, String v, VoidCallback apply) async {
    apply();
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    await p.setString(key, v);
  }

  /// Languages offered in the learning settings pickers, by code.
  static const languages = <String, String>{
    'es': 'Español',
    'en': 'English',
    'fr': 'Français',
    'de': 'Deutsch',
    'it': 'Italiano',
    'pt': 'Português',
    'nl': 'Nederlands',
    'sv': 'Svenska',
    'no': 'Norsk',
    'da': 'Dansk',
    'fi': 'Suomi',
    'pl': 'Polski',
    'cs': 'Čeština',
    'ro': 'Română',
    'el': 'Ελληνικά',
    'tr': 'Türkçe',
    'ru': 'Русский',
    'uk': 'Українська',
    'ja': '日本語',
    'ko': '한국어',
    'zh': '中文',
    'ar': 'العربية',
    'hi': 'हिन्दी',
  };
}
