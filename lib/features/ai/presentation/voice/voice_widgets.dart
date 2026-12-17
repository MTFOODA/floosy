import 'dart:async';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/theme/app_design_system.dart';
import '../../../../domain/entities/assistant_voice_clip.dart';

/// موجة من قياسات فعلية؛ عند غياب القياس تعرض خطًا هادئًا بدل نشاط وهمي.
class AudioWaveformWidget extends StatelessWidget {
  final List<double> levels;
  final double progress;
  const AudioWaveformWidget({
    super.key,
    required this.levels,
    this.progress = 1,
  });
  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size(double.infinity, 24),
    painter: _WavePainter(
      levels,
      progress,
      FloosyDesign.primaryPurple,
      context.fc.textMuted,
    ),
  );
}

/// يرسم عينات الشدة مع لونين لجزء التشغيل المنقضي والمتبقي.
class _WavePainter extends CustomPainter {
  final List<double> levels;
  final double progress;
  final Color active, inactive;
  _WavePainter(this.levels, this.progress, this.active, this.inactive);
  @override
  void paint(Canvas canvas, Size size) {
    final count = (size.width / 5).floor();
    for (var i = 0; i < count; i++) {
      final level = levels.isEmpty
          ? 0.0
          : levels[(i * levels.length / count).floor()];
      final h = 2 + level.clamp(0, 1) * (size.height - 2);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * 5, (size.height - h) / 2, 2.5, h),
          const Radius.circular(2),
        ),
        Paint()
          ..color = i / count <= progress
              ? active
              : inactive.withValues(alpha: .35),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WavePainter old) => true;
}

/// تحكم قفل التسجيل؛ الإيقاف والمعاينة والمسح كلها خطوات محلية قبل الإرسال.
class VoiceRecordingOverlay extends StatefulWidget {
  final bool locked, paused, finishing;
  final Stopwatch elapsed;
  final ValueNotifier<double> amplitude;
  final VoidCallback pause, preview, discard;
  const VoiceRecordingOverlay({
    super.key,
    required this.locked,
    required this.paused,
    required this.finishing,
    required this.elapsed,
    required this.amplitude,
    required this.pause,
    required this.preview,
    required this.discard,
  });
  @override
  State<VoiceRecordingOverlay> createState() => _VoiceRecordingOverlayState();
}

/// المؤقت يعيد بناء سطر التسجيل فقط، ولا يلمس قائمة الرسائل.
class _VoiceRecordingOverlayState extends State<VoiceRecordingOverlay> {
  Timer? timer;
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    final seconds = widget.elapsed.elapsed.inSeconds;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.fc.primarySurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: FloosyDesign.primaryPurple.withValues(alpha: .2),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  widget.locked ? Icons.lock_rounded : Icons.mic_rounded,
                  size: 15,
                  color: FloosyDesign.primaryPurple,
                ),
                const SizedBox(width: 7),
                Text(
                  '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ValueListenableBuilder<double>(
                    valueListenable: widget.amplitude,
                    builder: (_, level, __) =>
                        AudioWaveformWidget(levels: List.filled(32, level)),
                  ),
                ),
                IconButton(
                  tooltip: l['cancel'],
                  onPressed: widget.discard,
                  icon: const Icon(Icons.close_rounded, size: 19),
                ),
              ],
            ),
            if (widget.locked)
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: widget.finishing ? null : widget.pause,
                    icon: Icon(
                      widget.paused
                          ? Icons.play_arrow_rounded
                          : Icons.pause_rounded,
                      size: 17,
                    ),
                    label: Text(l[widget.paused ? 'aiResume' : 'aiPause']),
                  ),
                  TextButton.icon(
                    onPressed: widget.finishing ? null : widget.preview,
                    icon: const Icon(Icons.stop_circle_outlined, size: 17),
                    label: Text(l['aiPreview']),
                  ),
                ],
              ),
            if (!widget.locked)
              Text(
                l['aiVoiceGestureHint'],
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 10, color: context.fc.textMuted),
              ),
          ],
        ),
      ),
    );
  }
}

/// فقاعة تسجيل محلي حقيقي مع التشغيل والتقدم والنص المستخرج، دون تشغيل تلقائي.
class VoiceMessageBubble extends StatefulWidget {
  final AssistantVoiceClip clip;
  final String? transcript;
  final ValueChanged<bool>? onPlaying;
  final ValueChanged<double>? onLevel;
  const VoiceMessageBubble({
    super.key,
    required this.clip,
    this.transcript,
    this.onPlaying,
    this.onLevel,
  });
  @override
  State<VoiceMessageBubble> createState() => _VoiceMessageBubbleState();
}

/// كل فقاعة تتخلص من اشتراكات المشغل عند الخروج أو حذف الرسالة.
class _VoiceMessageBubbleState extends State<VoiceMessageBubble>
    with WidgetsBindingObserver {
  AudioPlayer? player;
  StreamSubscription<Duration>? positionStream;
  StreamSubscription<PlayerState>? stateStream;
  Duration position = Duration.zero;
  bool playing = false, failed = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && playing) {
      unawaited(player?.pause());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(positionStream?.cancel());
    unawaited(stateStream?.cancel());
    unawaited(player?.dispose());
    super.dispose();
  }

  /// قراءة التسجيل من الذاكرة؛ لا ننشئ رابطًا عامًا أو ملفًا خارج المخزن.
  Future<void> toggle() async {
    try {
      if (player == null) {
        player = AudioPlayer();
        positionStream = player!.onPositionChanged.listen((p) {
          if (mounted) setState(() => position = p);
          final levels = widget.clip.levels;
          if (levels.isNotEmpty && widget.clip.duration.inMilliseconds > 0) {
            final index =
                ((p.inMilliseconds / widget.clip.duration.inMilliseconds) *
                        levels.length)
                    .floor()
                    .clamp(0, levels.length - 1);
            widget.onLevel?.call(levels[index]);
          }
        });
        stateStream = player!.onPlayerStateChanged.listen((s) {
          if (!mounted) return;
          setState(() => playing = s == PlayerState.playing);
          widget.onPlaying?.call(playing);
          if (!playing) widget.onLevel?.call(0);
        });
      }
      if (playing) {
        await player!.pause();
      } else {
        await player!.play(
          BytesSource(widget.clip.bytes, mimeType: 'audio/wav'),
        );
      }
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    final total = widget.clip.duration.inMilliseconds;
    return Container(
      padding: const EdgeInsets.all(10),
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: context.fc.primarySurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.fc.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: l[playing ? 'aiPause' : 'aiPlay'],
                onPressed: toggle,
                icon: Icon(
                  playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  color: FloosyDesign.primaryPurple,
                ),
              ),
              Expanded(
                child: GestureDetector(
                  onTapDown: (event) {
                    final box = context.findRenderObject() as RenderBox?;
                    if (player == null || box == null) return;
                    final fraction =
                        (event.localPosition.dx / (box.size.width - 80)).clamp(
                          0.0,
                          1.0,
                        );
                    unawaited(
                      player!.seek(
                        Duration(milliseconds: (total * fraction).round()),
                      ),
                    );
                  },
                  child: AudioWaveformWidget(
                    levels: widget.clip.levels,
                    progress: total == 0
                        ? 0
                        : (position.inMilliseconds / total).clamp(0, 1),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${widget.clip.duration.inMinutes}:${(widget.clip.duration.inSeconds % 60).toString().padLeft(2, '0')}',
                style: TextStyle(fontSize: 11, color: context.fc.textSecondary),
              ),
            ],
          ),
          if (failed)
            Text(
              l['aiPlaybackError'],
              style: TextStyle(fontSize: 12, color: context.fc.textSecondary),
            ),
          if (widget.transcript != null)
            Text(
              widget.transcript!,
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: context.fc.textSecondary,
              ),
            ),
        ],
      ),
    );
  }
}
