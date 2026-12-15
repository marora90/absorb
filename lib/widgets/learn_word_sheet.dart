import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/audio_player_service.dart';
import '../services/dictionary_service.dart';
import '../services/known_words.dart';
import '../services/learning_controller.dart';
import '../services/learning_settings.dart';
import '../services/sentence_translator.dart';
import '../services/transcript_line_store.dart';
import '../services/vocab_store.dart';
import 'adaptive_modal.dart';
import 'dictionary_sheet.dart';
import 'expressive.dart';

/// Opens the learner's view of a word tapped in the live transcript: its
/// definition in the book's language, the sentence it was heard in with a
/// translation to reveal, and a button to save it to the vocabulary list.
/// Pauses the book while open (a setting) and picks it back up after.
Future<void> showLearnWordSheet(
    BuildContext context, String rawWord, TranscriptLine line) async {
  final word = DictionaryService.cleanWord(rawWord);
  if (word.isEmpty) return;
  final settings = LearningSettings.instance;
  await settings.ensureLoaded();
  final player = AudioPlayerService();
  final wasPlaying = player.isPlaying;
  if (wasPlaying && settings.pauseOnLookup) await player.pause();
  if (!context.mounted) return;
  await showAppSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => LearnWordSheet(word: word, line: line),
  );
  if (wasPlaying && settings.pauseOnLookup && !player.isPlaying) {
    await player.play();
  }
}

class LearnWordSheet extends StatefulWidget {
  final String word;
  final TranscriptLine line;
  const LearnWordSheet({super.key, required this.word, required this.line});

  @override
  State<LearnWordSheet> createState() => _LearnWordSheetState();
}

class _LearnWordSheetState extends State<LearnWordSheet> {
  late String _word = widget.word;
  late final String? _language = LearningController.instance.currentLanguage();
  late Future<DictionaryResult> _lookup =
      DictionaryService.lookup(_word, language: _language);
  String? _translation;
  String? _translationError;
  bool _translating = false;
  bool _showTranslation = false;
  VocabEntry? _saved;

  String get _itemId => AudioPlayerService().currentItemId ?? '';

  @override
  void initState() {
    super.initState();
    unawaited(VocabStore.instance.ensureLoaded().then((_) {
      if (!mounted) return;
      setState(() => _saved =
          VocabStore.instance.find(_itemId, widget.line.start, _word));
    }));
    _translation = SentenceTranslator.instance
        .cached(widget.line.text, source: _language);
    if (LearningSettings.instance.alwaysTranslate) _reveal();
  }

  void _lookupWord(String word) {
    setState(() {
      _word = word;
      _lookup = DictionaryService.lookup(word, language: _language);
      _saved = VocabStore.instance.find(_itemId, widget.line.start, word);
    });
  }

  Future<String?> _translate() async {
    if (_translation != null) return _translation;
    setState(() {
      _translating = true;
      _translationError = null;
    });
    try {
      final out = await SentenceTranslator.instance
          .translate(widget.line.text, source: _language);
      if (mounted) setState(() => _translation = out);
      return out;
    } on TranslationFailure catch (e) {
      if (mounted) setState(() => _translationError = e.code);
      return null;
    } finally {
      if (mounted) setState(() => _translating = false);
    }
  }

  void _reveal() {
    setState(() => _showTranslation = true);
    unawaited(_translate());
  }

  Future<void> _save(DictionaryResult? result) async {
    if (_saved != null) {
      await VocabStore.instance.remove(_saved!.id);
      if (mounted) setState(() => _saved = null);
      return;
    }
    final player = AudioPlayerService();
    final def = result?.status == DictionaryStatus.found
        ? result!.meanings.firstOrNull?.definitions.firstOrNull?.definition
        : null;
    // Saving it means learning it: it can't be known as well.
    await KnownWords.instance.setKnown(_language, _word, false);
    final entry = await VocabStore.instance.add(VocabEntry(
      id: DateTime.now().microsecondsSinceEpoch.toRadixString(36),
      word: _word,
      sentence: widget.line.text.trim(),
      translation: _translation,
      definition: def,
      language: _language,
      itemId: _itemId,
      episodeId: player.currentEpisodeId,
      bookTitle: player.currentTitle,
      start: widget.line.start,
      end: widget.line.end,
      added: DateTime.now(),
    ));
    if (mounted) setState(() => _saved = entry);
    // Fill the translation in once it lands, so the card has it.
    if (_translation == null && !_translating) {
      final t = await _translate();
      if (t != null) await VocabStore.instance.update(entry.copyWith(translation: t));
    }
  }

  String _errorText(AppLocalizations l, String code) => switch (code) {
        'no_source' => l.learnTranslateNoSource,
        'not_configured' => l.learnTranslateNotConfigured,
        'quota' => l.learnTranslateQuota,
        _ => l.learnTranslateFailed,
      };

  /// The sentence with the looked-up word picked out.
  Widget _sentence(ColorScheme cs, TextTheme tt) {
    final words = widget.line.words;
    final target = _word.toLowerCase();
    return Text.rich(
      TextSpan(children: [
        for (var i = 0; i < words.length; i++) ...[
          if (i > 0) const TextSpan(text: ' '),
          TextSpan(
            text: words[i],
            style: DictionaryService.cleanWord(words[i]).toLowerCase() == target
                ? TextStyle(color: cs.primary, fontWeight: FontWeight.w700)
                : null,
          ),
        ],
      ]),
      style: tt.bodyLarge?.copyWith(height: 1.4),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l = AppLocalizations.of(context)!;
    return SafeArea(
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
        child: FutureBuilder<DictionaryResult>(
          future: _lookup,
          builder: (context, snap) {
            final result = snap.data;
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(children: [
                    Expanded(
                      child: Text(_word,
                          style: tt.headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w700)),
                    ),
                    FilledButton.tonalIcon(
                      icon: Icon(_saved != null
                          ? Icons.bookmark_added_rounded
                          : Icons.bookmark_add_outlined),
                      label: Text(_saved != null ? l.learnSaved : l.learnSaveWord),
                      onPressed: () => _save(result),
                    ),
                  ]),
                  AnimatedBuilder(
                    animation: KnownWords.instance,
                    builder: (context, _) {
                      final known =
                          KnownWords.instance.isKnown(_language, _word);
                      return Align(
                        alignment: Alignment.centerLeft,
                        child: FilterChip(
                          avatar: Icon(
                              known
                                  ? Icons.check_circle_rounded
                                  : Icons.check_circle_outline_rounded,
                              size: 18),
                          showCheckmark: false,
                          label: Text(l.learnMarkKnown),
                          selected: known,
                          onSelected: (v) => KnownWords.instance
                              .setKnown(_language, _word, v),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  // The sentence, with its translation and replay.
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _sentence(cs, tt),
                        const SizedBox(height: 8),
                        if (_showTranslation)
                          _translating
                              ? Row(children: [
                                  const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: AdaptiveSpinner(strokeWidth: 1.5)),
                                  const SizedBox(width: 8),
                                  Text(l.learnTranslating,
                                      style: tt.bodyMedium?.copyWith(
                                          color: cs.onSurfaceVariant)),
                                ])
                              : Text(
                                  _translation ??
                                      _errorText(l, _translationError ?? ''),
                                  style: tt.bodyMedium?.copyWith(
                                      color: cs.onSurfaceVariant,
                                      fontStyle: FontStyle.italic),
                                ),
                        Wrap(spacing: 4, children: [
                          if (!_showTranslation)
                            TextButton.icon(
                              icon: const Icon(Icons.translate_rounded, size: 18),
                              label: Text(l.learnShowTranslation),
                              onPressed: _reveal,
                            ),
                          TextButton.icon(
                            icon: const Icon(Icons.replay_rounded, size: 18),
                            label: Text(l.learnReplay),
                            onPressed: () {
                              Navigator.of(context).pop();
                              unawaited(LearningController.instance.replay());
                            },
                          ),
                        ]),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (result == null)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Center(child: AdaptiveSpinner(strokeWidth: 2)),
                    )
                  else if (result.status == DictionaryStatus.found)
                    ...buildDictionaryMeanings(result, cs, tt,
                        onLookup: _lookupWord)
                  else
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        result.status == DictionaryStatus.notFound
                            ? l.dictionaryNotFound
                            : l.dictionaryError,
                        style:
                            tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
