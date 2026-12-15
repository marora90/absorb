import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import '../services/audio_player_service.dart';
import '../services/file_export.dart';
import '../services/learning_controller.dart';
import '../services/vocab_store.dart';
import '../widgets/absorbing_shared.dart' show fmtTime;
import '../widgets/expressive.dart';
import '../widgets/overlay_toast.dart';
import 'comprehension_screen.dart';
import 'language_learning_settings_screen.dart';

/// The words saved from the live transcript, newest first, each with the
/// sentence it was heard in. Exports to Anki with the sentences' audio.
class VocabScreen extends StatefulWidget {
  const VocabScreen({super.key});

  @override
  State<VocabScreen> createState() => _VocabScreenState();
}

class _VocabScreenState extends State<VocabScreen> {
  bool _exporting = false;
  int _done = 0;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    VocabStore.instance.ensureLoaded();
  }

  Future<void> _export(bool withAudio) async {
    final l = AppLocalizations.of(context)!;
    setState(() {
      _exporting = true;
      _done = 0;
      _total = VocabStore.instance.entries.length;
    });
    try {
      final path = await VocabStore.instance.exportAnkiZip(
        api: AudioPlayerService().currentApi,
        withAudio: withAudio,
        onProgress: (d, t) {
          if (mounted) {
            setState(() {
              _done = d;
              _total = t;
            });
          }
        },
      );
      final zip = File(path);
      await FileExport.save(
        fileName: zip.uri.pathSegments.last,
        size: await zip.length(),
        dialogTitle: l.learnExportAnki,
        fetch: (out) async => zip.copy(out.path),
      );
      if (zip.existsSync()) await zip.delete();
    } catch (e) {
      debugPrint('[Vocab] export failed: $e');
      if (mounted) showOverlayToast(context, l.learnExportFailed);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _playFrom(VocabEntry e) async {
    final p = AudioPlayerService();
    if (p.currentItemId != e.itemId || p.currentEpisodeId != e.episodeId) {
      return;
    }
    await p.seekTo(Duration(
        milliseconds: ((e.start - 0.15).clamp(0.0, double.infinity) * 1000).round()));
    if (!p.isPlaying) await p.play();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return AnimatedBuilder(
      animation: VocabStore.instance,
      builder: (context, _) {
        final entries = VocabStore.instance.entries;
        final playingId = AudioPlayerService().currentItemId;
        return Scaffold(
          appBar: AppBar(
            title: Text(l.learnVocabList),
            actions: [
              PopupMenuButton<String>(
                icon: const Icon(Icons.ios_share_rounded),
                tooltip: l.learnExportAnki,
                enabled: entries.isNotEmpty && !_exporting,
                onSelected: (v) => _export(v == 'audio'),
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'audio', child: Text(l.learnExportAnkiAudio)),
                  PopupMenuItem(value: 'text', child: Text(l.learnExportAnkiNoAudio)),
                ],
              ),
              IconButton(
                icon: const Icon(Icons.insights_rounded),
                tooltip: l.learnComprehension,
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const ComprehensionScreen())),
              ),
              IconButton(
                icon: const Icon(Icons.settings_outlined),
                tooltip: l.learnTitle,
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const LanguageLearningSettingsScreen())),
              ),
            ],
            bottom: _exporting
                ? PreferredSize(
                    preferredSize: const Size.fromHeight(28),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Column(children: [
                        Text(l.learnExporting(_done, _total), style: tt.bodySmall),
                        const SizedBox(height: 4),
                        LinearProgressIndicator(
                            value: _total == 0 ? null : _done / _total),
                      ]),
                    ),
                  )
                : null,
          ),
          body: entries.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.style_outlined,
                          size: 48, color: cs.onSurface.withValues(alpha: 0.15)),
                      const SizedBox(height: 12),
                      Text(l.learnVocabEmpty,
                          textAlign: TextAlign.center,
                          style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                    ]),
                  ),
                )
              : ListView.separated(
                  itemCount: entries.length + 1,
                  separatorBuilder: (_, i) =>
                      i == 0 ? const SizedBox.shrink() : const Divider(height: 1),
                  itemBuilder: (context, i) {
                    if (i == 0) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                        child: Text(l.learnVocabCount(entries.length),
                            style: tt.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
                      );
                    }
                    final e = entries[i - 1];
                    final here = e.itemId == playingId &&
                        e.episodeId == AudioPlayerService().currentEpisodeId;
                    return Dismissible(
                      key: ValueKey(e.id),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        color: cs.errorContainer,
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 24),
                        child: Icon(Icons.delete_outline_rounded,
                            color: cs.onErrorContainer),
                      ),
                      onDismissed: (_) {
                        VocabStore.instance.remove(e.id);
                        showOverlayToast(context, l.learnWordDeleted,
                            icon: Icons.delete_outline_rounded);
                      },
                      child: ListTile(
                        isThreeLine: true,
                        title: Text(e.word,
                            style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (e.definition != null)
                              Text(e.definition!,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: tt.bodyMedium),
                            const SizedBox(height: 2),
                            Text(e.sentence,
                                style: tt.bodySmall?.copyWith(height: 1.35)),
                            if (e.translation != null)
                              Text(e.translation!,
                                  style: tt.bodySmall?.copyWith(
                                      color: cs.onSurfaceVariant,
                                      fontStyle: FontStyle.italic,
                                      height: 1.35)),
                            const SizedBox(height: 2),
                            Text(
                              [
                                if (e.bookTitle != null) e.bookTitle!,
                                fmtTime(e.start),
                                DateFormat.yMMMd().format(e.added),
                              ].join(' · '),
                              style: tt.labelSmall
                                  ?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                        trailing: here
                            ? IconButton(
                                icon: const Icon(Icons.play_circle_outline_rounded),
                                tooltip: l.learnPlayFromHere,
                                onPressed: () async {
                                  await LearningController.instance.reset();
                                  await _playFrom(e);
                                },
                              )
                            : null,
                      ),
                    );
                  },
                ),
          floatingActionButton: _exporting
              ? const FloatingActionButton(
                  onPressed: null, child: AdaptiveSpinner(strokeWidth: 2))
              : null,
        );
      },
    );
  }
}
