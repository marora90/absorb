import 'dart:async';

import 'package:flutter/foundation.dart';

import 'audio_player_service.dart';
import 'learning_settings.dart';
import 'lyrics_service.dart';
import 'transcript_line_store.dart';
import 'transcription_service.dart';

/// The learning tools' playback side: replaying the sentence being spoken,
/// looping it, and hearing it once more slowly. Works off the live
/// transcript's lines, so it does nothing while the transcript is off.
class LearningController extends ChangeNotifier {
  LearningController._();
  static final LearningController instance = LearningController._();

  /// Slow replays play at this speed, then the old speed comes back.
  static const double slowSpeed = 0.75;

  /// The line being looped, or null when nothing is.
  TranscriptLine? _loop;
  TranscriptLine? get looping => _loop;

  /// The line a slow replay is playing, and the speed to go back to after.
  TranscriptLine? _slowLine;
  double? _restoreSpeed;
  bool get slowReplaying => _slowLine != null;

  Timer? _watch;

  /// Shadowing: the book pauses after every sentence for about as long as
  /// the sentence took, so you can say it back, then carries on by itself.
  bool _shadowing = false;
  bool get shadowing => _shadowing;

  /// The sentence shadowing is waiting to finish, the one it last paused
  /// after, and the timer that picks the book back up.
  TranscriptLine? _shadowLine;
  double? _shadowPausedAfter;
  Timer? _shadowResume;

  /// True while shadowing has the book paused for you to repeat a sentence.
  bool get shadowPaused => _shadowResume != null;

  /// How long to leave for repeating a sentence: its own length and a bit,
  /// since saying it back is slower than hearing it.
  @visibleForTesting
  static Duration shadowGap(TranscriptLine l, {double speed = 1}) {
    final spoken = (lineEnd(l) - l.start) / (speed <= 0 ? 1 : speed);
    final secs = (spoken * 1.3 + 0.8).clamp(2.0, 15.0);
    return Duration(milliseconds: (secs * 1000).round());
  }

  Future<void> toggleShadowing() async {
    _shadowing = !_shadowing;
    _shadowLine = null;
    _shadowPausedAfter = null;
    final resume = _shadowResume;
    _shadowResume = null;
    resume?.cancel();
    if (_shadowing) {
      _ensureWatch();
    } else {
      _stopWatchIfIdle();
      // Turned off during a pause: carry on rather than leave it stopped.
      if (resume != null && !AudioPlayerService().isPlaying) {
        await AudioPlayerService().play();
      }
    }
    notifyListeners();
  }

  /// Skip the rest of a shadowing pause.
  Future<void> resumeNow() async {
    final t = _shadowResume;
    if (t == null) return;
    t.cancel();
    _shadowResume = null;
    notifyListeners();
    await AudioPlayerService().play();
  }

  /// The language the playing item is narrated in, as a language code: what
  /// Whisper detected or the book is tagged with, else the learning setting.
  String? currentLanguage() {
    final key = LyricsService.instance.activeKey;
    final known = TranscriptionService.instance.languageFor(key);
    if (known != null) return known;
    final fallback = LearningSettings.instance.sourceLang;
    return fallback.isEmpty ? null : fallback;
  }

  /// The line to replay. A tap just after a line started means "the one
  /// before", the way a music player's back button works.
  @visibleForTesting
  static TranscriptLine? replayTarget(
      TranscriptLine? current, TranscriptLine? previous, double heard) {
    if (current == null) return previous;
    if (previous != null && heard - current.start < 1.2) return previous;
    return current;
  }

  TranscriptLine? _previousOf(TranscriptLine line) {
    final key = LyricsService.instance.activeKey;
    if (key == null) return null;
    return TranscriptLineStore.instance.lineBefore(key, line.start);
  }

  double get _heard =>
      AudioPlayerService().position.inMilliseconds / 1000.0 -
      LyricsService.instance.offsetSeconds;

  Future<void> _seekToLine(TranscriptLine line) async {
    final at = (line.start - 0.15).clamp(0.0, double.infinity);
    // The transcript is held back by the sync offset, so the audio has to go
    // to where that line is heard, not where it is drawn.
    final pos = at + LyricsService.instance.offsetSeconds;
    await AudioPlayerService()
        .seekTo(Duration(milliseconds: (pos.clamp(0.0, double.infinity) * 1000).round()));
    final p = AudioPlayerService();
    if (!p.isPlaying) await p.play();
  }

  /// Back to the start of the sentence being spoken, or the one before it.
  Future<void> replay({bool slow = false}) async {
    final cur = LyricsService.instance.current;
    final line = replayTarget(
        cur, cur == null ? null : _previousOf(cur), _heard);
    if (line == null) return;
    if (slow) {
      _restoreSpeed ??= AudioPlayerService().speed;
      _slowLine = line;
      await AudioPlayerService().setSpeed(slowSpeed);
      _ensureWatch();
      notifyListeners();
    }
    await _seekToLine(line);
  }

  /// Loop the sentence being spoken, or stop looping.
  Future<void> toggleLoop() async {
    if (_loop != null) {
      _loop = null;
      _stopWatchIfIdle();
      notifyListeners();
      return;
    }
    final cur = LyricsService.instance.current;
    if (cur == null) return;
    _loop = cur;
    _ensureWatch();
    notifyListeners();
  }

  /// Ends looping and slow replay, as when the transcript is turned off.
  Future<void> reset() async {
    final restore = _restoreSpeed;
    _loop = null;
    _shadowing = false;
    _shadowLine = null;
    _shadowPausedAfter = null;
    _shadowResume?.cancel();
    _shadowResume = null;
    _slowLine = null;
    _restoreSpeed = null;
    _watch?.cancel();
    _watch = null;
    if (restore != null) await AudioPlayerService().setSpeed(restore);
    notifyListeners();
  }

  void _ensureWatch() {
    _watch ??= Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  }

  void _stopWatchIfIdle() {
    if (_loop == null && _slowLine == null && !_shadowing) {
      _watch?.cancel();
      _watch = null;
    }
  }

  /// Where a sentence is over: a beat after its last word starts, so the
  /// word isn't cut off, but before the next sentence gets going.
  @visibleForTesting
  static double lineEnd(TranscriptLine l) => l.wordStarts.isNotEmpty
      ? (l.wordStarts.last + 0.6).clamp(l.wordStarts.last, l.end + 0.3)
      : l.end + 0.1;

  bool _seeking = false;

  Future<void> _tick() async {
    if (!LyricsService.instance.isOn) {
      await reset();
      return;
    }
    if (_seeking) return;
    final heard = _heard;
    final slow = _slowLine;
    if (slow != null && (heard > lineEnd(slow) + 0.2 || heard < slow.start - 2)) {
      final restore = _restoreSpeed;
      _slowLine = null;
      _restoreSpeed = null;
      if (restore != null) await AudioPlayerService().setSpeed(restore);
      notifyListeners();
    }
    final loop = _loop;
    if (loop != null && AudioPlayerService().isPlaying) {
      // A seek well away from the looped sentence means the listener moved
      // on: let it go rather than drag them back.
      if (heard < loop.start - 3 || heard > lineEnd(loop) + 5) {
        _loop = null;
        notifyListeners();
      } else if (heard >= lineEnd(loop)) {
        _seeking = true;
        try {
          await _seekToLine(loop);
        } finally {
          _seeking = false;
        }
      }
    }
    if (_shadowing && _loop == null) await _shadowTick(heard);
    _stopWatchIfIdle();
  }

  Future<void> _shadowTick(double heard) async {
    final player = AudioPlayerService();
    if (_shadowResume != null) {
      // Played on by hand during the pause: the pause is over.
      if (player.isPlaying) {
        _shadowResume!.cancel();
        _shadowResume = null;
        notifyListeners();
      }
      return;
    }
    if (!player.isPlaying) return;
    // Gone back before the sentence last paused after: pause after it again.
    final after = _shadowPausedAfter;
    if (after != null && heard < after - 0.5) _shadowPausedAfter = null;
    final line = _shadowLine;
    if (line != null && _shadowPausedAfter != line.start) {
      // Jumped away from it (a seek): don't pause for a sentence not heard.
      if (heard > lineEnd(line) + 3 || heard < line.start - 1) {
        _shadowLine = null;
        return;
      }
      // The transcript moves on to the next sentence a beat before this
      // one's last word is done, so this one is held until it really is.
      if (heard < lineEnd(line)) return;
    } else {
      final cur = LyricsService.instance.current;
      if (cur != null && !cur.approx && cur.start != _shadowPausedAfter) {
        _shadowLine = cur;
      }
      return;
    }
    _shadowPausedAfter = line.start;
    await player.pause();
    _shadowResume = Timer(shadowGap(line, speed: player.speed), () {
      _shadowResume = null;
      notifyListeners();
      if (_shadowing && !AudioPlayerService().isPlaying) {
        AudioPlayerService().play();
      }
    });
    notifyListeners();
  }
}
