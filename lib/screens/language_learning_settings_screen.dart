import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/learning_settings.dart';
import '../services/vocab_store.dart';
import 'comprehension_screen.dart';
import 'vocab_screen.dart';

/// Settings for the learning tools on the live transcript.
class LanguageLearningSettingsScreen extends StatefulWidget {
  const LanguageLearningSettingsScreen({super.key});

  @override
  State<LanguageLearningSettingsScreen> createState() =>
      _LanguageLearningSettingsScreenState();
}

class _LanguageLearningSettingsScreenState
    extends State<LanguageLearningSettingsScreen> {
  final _s = LearningSettings.instance;
  late final _libreUrl = TextEditingController();
  late final _libreKey = TextEditingController();
  late final _deeplKey = TextEditingController();
  late final _email = TextEditingController();
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    await _s.ensureLoaded();
    await VocabStore.instance.ensureLoaded();
    _libreUrl.text = _s.libreUrl;
    _libreKey.text = _s.libreKey;
    _deeplKey.text = _s.deeplKey;
    _email.text = _s.myMemoryEmail;
    if (mounted) setState(() => _loaded = true);
  }

  @override
  void dispose() {
    _libreUrl.dispose();
    _libreKey.dispose();
    _deeplKey.dispose();
    _email.dispose();
    super.dispose();
  }

  Widget _field(TextEditingController c, String label, Future<void> Function(String) save,
          {bool secret = false, TextInputType? type}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: TextField(
          controller: c,
          obscureText: secret,
          keyboardType: type,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: save,
        ),
      );

  Widget _languagePicker(String value, String unsetLabel,
          Future<void> Function(String) save) =>
      DropdownButton<String>(
        value: value,
        underline: const SizedBox.shrink(),
        items: [
          DropdownMenuItem(value: '', child: Text(unsetLabel)),
          for (final e in LearningSettings.languages.entries)
            DropdownMenuItem(value: e.key, child: Text(e.value)),
        ],
        onChanged: (v) => save(v ?? ''),
      );

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final hint = tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.35);
    return Scaffold(
      appBar: AppBar(title: Text(l.learnTitle)),
      body: !_loaded
          ? const SizedBox.shrink()
          : AnimatedBuilder(
              animation: Listenable.merge([_s, VocabStore.instance]),
              builder: (context, _) => ListView(
                children: [
                  SwitchListTile(
                    title: Text(l.learnEnable),
                    subtitle: Text(l.learnEnableHint, style: hint),
                    value: _s.enabled,
                    onChanged: _s.setEnabled,
                  ),
                  SwitchListTile(
                    title: Text(l.learnPauseOnLookup),
                    value: _s.pauseOnLookup,
                    onChanged: _s.setPauseOnLookup,
                  ),
                  SwitchListTile(
                    title: Text(l.learnAlwaysTranslate),
                    subtitle: Text(l.learnAlwaysTranslateHint, style: hint),
                    value: _s.alwaysTranslate,
                    onChanged: _s.setAlwaysTranslate,
                  ),
                  SwitchListTile(
                    title: Text(l.learnHighlightUnknown),
                    subtitle: Text(l.learnHighlightUnknownHint, style: hint),
                    value: _s.highlightUnknown,
                    onChanged: _s.setHighlightUnknown,
                  ),
                  ListTile(
                    leading: const Icon(Icons.style_outlined),
                    title: Text(l.learnVocabList),
                    subtitle: Text(
                        l.learnVocabCount(VocabStore.instance.entries.length)),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const VocabScreen())),
                  ),
                  ListTile(
                    leading: const Icon(Icons.insights_rounded),
                    title: Text(l.learnComprehension),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const ComprehensionScreen())),
                  ),
                  const Divider(),
                  ListTile(
                    title: Text(l.learnBookLanguage),
                    subtitle: Text(l.learnBookLanguageHint, style: hint),
                    trailing: _languagePicker(
                        _s.sourceLang, l.learnLanguageUnset, _s.setSourceLang),
                  ),
                  ListTile(
                    title: Text(l.learnTranslateInto),
                    trailing: _languagePicker(
                        _s.targetLang, l.learnDeviceLanguage, _s.setTargetLang),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Text(l.learnTranslationService, style: tt.bodyLarge),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SegmentedButton<TranslationProvider>(
                      segments: [
                        ButtonSegment(
                            value: TranslationProvider.myMemory,
                            label: Text(l.learnServiceMyMemory)),
                        ButtonSegment(
                            value: TranslationProvider.libreTranslate,
                            label: Text(l.learnServiceLibre)),
                        ButtonSegment(
                            value: TranslationProvider.deepL,
                            label: Text(l.learnServiceDeepl)),
                      ],
                      selected: {_s.provider},
                      showSelectedIcon: false,
                      onSelectionChanged: (v) => _s.setProvider(v.first),
                    ),
                  ),
                  const SizedBox(height: 12),
                  ...switch (_s.provider) {
                    TranslationProvider.myMemory => [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                          child: Text(l.learnMyMemoryHint, style: hint),
                        ),
                        _field(_email, l.learnMyMemoryEmail, _s.setMyMemoryEmail,
                            type: TextInputType.emailAddress),
                      ],
                    TranslationProvider.libreTranslate => [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                          child: Text(l.learnLibreHint, style: hint),
                        ),
                        _field(_libreUrl, l.learnLibreUrl, _s.setLibreUrl,
                            type: TextInputType.url),
                        _field(_libreKey, l.learnApiKey, _s.setLibreKey,
                            secret: true),
                      ],
                    TranslationProvider.deepL => [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                          child: Text(l.learnDeeplHint, style: hint),
                        ),
                        _field(_deeplKey, l.learnApiKey, _s.setDeeplKey,
                            secret: true),
                      ],
                  },
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    child: Text(l.learnPrivacyNote, style: hint),
                  ),
                ],
              ),
            ),
    );
  }
}
