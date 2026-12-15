import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/audio_player_service.dart';
import '../services/known_words.dart';
import '../services/learning_controller.dart';
import '../services/lyrics_service.dart';
import '../services/transcript_line_store.dart';
import '../services/vocab_store.dart';
import '../widgets/expressive.dart';

/// For the book that is playing: how much of each chapter's transcript is
/// made of words you know, and the commonest ones you don't, to mark off.
class ComprehensionScreen extends StatefulWidget {
  const ComprehensionScreen({super.key});

  @override
  State<ComprehensionScreen> createState() => _ComprehensionScreenState();
}

class _ChapterRow {
  final String title;
  final double start;
  final double end;
  final Comprehension c;
  const _ChapterRow(this.title, this.start, this.end, this.c);
}

class _ComprehensionScreenState extends State<ComprehensionScreen> {
  String? _key;
  bool _loaded = false;
  int? _open;
  late final String? _lang = LearningController.instance.currentLanguage();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _key = LyricsService.instance.activeKey ?? LyricsService.playerKey();
    await KnownWords.instance.ensureLoaded();
    await VocabStore.instance.ensureLoaded();
    final key = _key;
    if (key != null) await TranscriptLineStore.instance.hydrate(key);
    if (mounted) setState(() => _loaded = true);
  }

  List<_ChapterRow> _rows(String key) {
    final p = AudioPlayerService();
    final known = KnownWords.instance;
    bool isKnown(String w) => known.isKnown(_lang, w);
    final chapters = p.chapters.whereType<Map<String, dynamic>>().toList();
    if (chapters.isEmpty) {
      final total = p.totalDuration > 0 ? p.totalDuration : double.infinity;
      return [
        _ChapterRow(p.currentTitle ?? '', 0, total,
            Comprehension.of(TranscriptLineStore.instance.linesBetween(key, 0, total), isKnown)),
      ];
    }
    return [
      for (final ch in chapters)
        () {
          final start = (ch['start'] as num?)?.toDouble() ?? 0;
          final end = (ch['end'] as num?)?.toDouble() ?? p.totalDuration;
          return _ChapterRow(
            (ch['title'] as String?) ?? '',
            start,
            end,
            Comprehension.of(
                TranscriptLineStore.instance.linesBetween(key, start, end), isKnown),
          );
        }(),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final key = _key;
    return Scaffold(
      appBar: AppBar(title: Text(l.learnComprehension)),
      body: !_loaded
          ? const Center(child: AdaptiveSpinner())
          : key == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(l.learnComprehensionNoBook,
                        textAlign: TextAlign.center,
                        style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                  ),
                )
              : AnimatedBuilder(
                  animation: Listenable.merge([KnownWords.instance, VocabStore.instance]),
                  builder: (context, _) {
                    final rows = _rows(key);
                    final pos = AudioPlayerService().position.inMilliseconds / 1000.0;
                    return ListView(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                          child: Text(
                            '${l.learnKnownCount(KnownWords.instance.count(_lang))}. '
                            '${l.learnComprehensionHint}',
                            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.35),
                          ),
                        ),
                        for (var i = 0; i < rows.length; i++)
                          _chapter(context, i, rows[i],
                              current: pos >= rows[i].start && pos < rows[i].end),
                      ],
                    );
                  },
                ),
    );
  }

  Widget _chapter(BuildContext context, int i, _ChapterRow row, {required bool current}) {
    final l = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final c = row.c;
    final has = c.words > 0;
    final open = _open == i && has;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          selected: current,
          title: Text(row.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: has
              ? Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(value: c.ratio, minHeight: 5),
                  ),
                )
              : Text(l.learnNotTranscribed,
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          trailing: has
              ? Text(l.learnChapterKnown('${(c.ratio * 100).round()}%'),
                  style: tt.labelLarge)
              : null,
          onTap: has ? () => setState(() => _open = open ? null : i) : null,
        ),
        if (open && c.unknown.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.learnTopUnknown, style: tt.labelMedium),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final w in c.unknown.take(15))
                      ActionChip(
                        label: Text(w),
                        avatar: const Icon(Icons.check_rounded, size: 16),
                        tooltip: l.learnMarkKnown,
                        onPressed: () => KnownWords.instance.setKnown(_lang, w, true),
                      ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}
