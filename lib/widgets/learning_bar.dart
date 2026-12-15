import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../screens/vocab_screen.dart';
import '../services/learning_controller.dart';
import '../services/learning_settings.dart';
import '../services/lyrics_service.dart';
import '../services/sentence_translator.dart';

/// The learning tools under the live transcript: the sentence's translation
/// (hidden until asked for, unless the setting says always), and buttons to
/// replay the sentence, replay it slowly, loop it, and open the vocabulary.
class LearningBar extends StatefulWidget {
  final Color ink;
  final bool compact;
  const LearningBar({super.key, required this.ink, this.compact = false});

  @override
  State<LearningBar> createState() => _LearningBarState();
}

class _LearningBarState extends State<LearningBar> {
  /// The line the translation below belongs to.
  double? _lineStart;
  bool _revealed = false;
  String? _translation;
  String? _error;
  bool _loading = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    LyricsService.instance.addListener(_onLine);
    LearningSettings.instance.addListener(_onLine);
    _onLine();
  }

  @override
  void dispose() {
    LyricsService.instance.removeListener(_onLine);
    LearningSettings.instance.removeListener(_onLine);
    super.dispose();
  }

  /// A new sentence hides the last one's translation again - unless the
  /// setting shows them always, in which case it fetches the new one.
  void _onLine() {
    final line = LyricsService.instance.current;
    final always = LearningSettings.instance.alwaysTranslate;
    if (line?.start == _lineStart && (!always || _revealed)) return;
    _lineStart = line?.start;
    _translation = null;
    _error = null;
    _loading = false;
    _revealed = always && line != null;
    if (_revealed) _fetch();
    if (mounted) setState(() {});
  }

  Future<void> _fetch() async {
    final line = LyricsService.instance.current;
    if (line == null) return;
    final id = ++_request;
    final language = LearningController.instance.currentLanguage();
    final hit = SentenceTranslator.instance.cached(line.text, source: language);
    if (hit != null) {
      _translation = hit;
      return;
    }
    setState(() => _loading = true);
    try {
      final out = await SentenceTranslator.instance
          .translate(line.text, source: language);
      if (!mounted || id != _request) return;
      setState(() {
        _translation = out;
        _loading = false;
      });
    } on TranslationFailure catch (e) {
      if (!mounted || id != _request) return;
      setState(() {
        _error = e.code;
        _loading = false;
      });
    }
  }

  void _toggleTranslation() {
    if (_revealed) {
      setState(() => _revealed = false);
      return;
    }
    setState(() => _revealed = true);
    unawaited(_fetch());
  }

  String _errorText(AppLocalizations l, String code) => switch (code) {
        'no_source' => l.learnTranslateNoSource,
        'not_configured' => l.learnTranslateNotConfigured,
        'quota' => l.learnTranslateQuota,
        _ => l.learnTranslateFailed,
      };

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final ink = widget.ink;
    final ctl = LearningController.instance;
    final size = widget.compact ? 20.0 : 22.0;

    Widget button(IconData icon, String tip, VoidCallback onTap,
            {bool on = false}) =>
        Tooltip(
          message: tip,
          child: InkResponse(
            onTap: onTap,
            radius: size + 4,
            child: Container(
              padding: EdgeInsets.all(widget.compact ? 7 : 9),
              decoration: on
                  ? BoxDecoration(
                      color: ink.withValues(alpha: 0.18),
                      shape: BoxShape.circle,
                    )
                  : null,
              child: Icon(icon,
                  size: size, color: ink.withValues(alpha: on ? 1 : 0.8)),
            ),
          ),
        );

    final translation = !_revealed
        ? null
        : _loading
            ? l.learnTranslating
            : _translation ?? (_error == null ? null : _errorText(l, _error!));

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (ctl.shadowPaused)
          GestureDetector(
            onTap: ctl.resumeNow,
            child: Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                color: ink.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.mic_none_rounded, size: 15, color: ink),
                const SizedBox(width: 6),
                Text(l.learnShadowYourTurn,
                    style: TextStyle(
                        color: ink,
                        fontSize: widget.compact ? 12 : 13,
                        fontWeight: FontWeight.w600)),
                const SizedBox(width: 6),
                Icon(Icons.skip_next_rounded,
                    size: 15, color: ink.withValues(alpha: 0.7)),
              ]),
            ),
          ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          alignment: Alignment.topCenter,
          child: translation == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: GestureDetector(
                    onTap: _toggleTranslation,
                    child: Text(
                      translation,
                      textAlign: TextAlign.center,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: ink.withValues(alpha: 0.7),
                        fontSize: widget.compact ? 12.5 : 14,
                        fontStyle: FontStyle.italic,
                        height: 1.3,
                      ),
                    ),
                  ),
                ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            button(Icons.replay_rounded, l.learnReplay, () => ctl.replay()),
            button(Icons.slow_motion_video_rounded, l.learnReplaySlow,
                () => ctl.replay(slow: true),
                on: ctl.slowReplaying),
            button(Icons.repeat_one_rounded, l.learnLoop, ctl.toggleLoop,
                on: ctl.looping != null),
            button(Icons.record_voice_over_rounded, l.learnShadowing,
                ctl.toggleShadowing,
                on: ctl.shadowing),
            button(Icons.translate_rounded,
                _revealed ? l.learnHideTranslation : l.learnShowTranslation,
                _toggleTranslation,
                on: _revealed),
            button(Icons.style_rounded, l.learnVocabList, () {
              Navigator.of(context, rootNavigator: true).push(
                  MaterialPageRoute(builder: (_) => const VocabScreen()));
            }),
          ],
        ),
      ],
    );
  }
}
