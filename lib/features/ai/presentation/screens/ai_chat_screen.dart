import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import '../../../../core/services/assistant_speech_service.dart';
import '../../../../core/services/held_assistant_speech_service.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/widgets/common/floosy_ai_avatar.dart';
import '../../../../domain/repositories/assistant_history_repository.dart';
import 'package:floosy/features/ai/presentation/cubit/ai_chat_cubit.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/theme/app_design_system.dart';
import '../widgets/ai_widgets.dart';
import '../widgets/assistant_cards.dart';
import '../widgets/ai_chat_composer.dart';
import '../widgets/ai_history_sheet.dart';
import '../widgets/ai_suggestions.dart';
import '../mascot/floosy_mascot.dart';
import '../mascot/mascot_state.dart';
import '../voice/assistant_read_aloud.dart';
import '../voice/voice_recording_controller.dart';
import '../voice/voice_widgets.dart';
import '../../../../domain/entities/assistant_voice_clip.dart';

/// صفحة فلوسي التفاعلية؛ تُبقي الحفظ والبيانات داخل مسار المساعد الموجود.
class AIChatScreen extends StatefulWidget {
  final AssistantSpeechService? speech;
  const AIChatScreen({super.key, this.speech});

  @override
  State<AIChatScreen> createState() => _AIChatScreenState();
}

/// تنسيق الصفحة وأحداثها فقط؛ الرسم والتسجيل والمكونات في ملفات مستقلة.
class _AIChatScreenState extends State<AIChatScreen>
    with WidgetsBindingObserver {
  late final HeldAssistantSpeechService _speech = HeldAssistantSpeechService(
    widget.speech ?? DeviceAssistantSpeechService.shared,
  );
  bool _voiceLocked = false, _finishingVoice = false;
  bool _rawVoice = false,
      _pausedVoice = false,
      _previewVoice = false,
      _transcribing = false;
  final _audioLevel = MascotAudioLevel();
  final _voiceElapsed = Stopwatch();
  final _recorder = VoiceRecordingController();
  final _readAloud = AssistantReadAloud();
  StreamSubscription<double>? _soundLevels;
  String? _voiceDraft;
  Timer? _holdTimer;
  int? _voicePointer;
  Offset? _voicePointerOrigin;
  bool _listening = false, _startingVoice = false;
  int _voiceGeneration = 0;
  final _inputController = TextEditingController();
  final _chatScroll = ScrollController();
  int _lastMessageCount = 0;
  bool _lastTyping = false;
  bool _updatingConsent = false;
  bool _clipPlaying = false;
  String? _lastConversationId;
  List<ChatMessage> get _messages => context.read<AIChatCubit>().state.messages;
  bool get _isTyping => context.read<AIChatCubit>().state.typing;
  bool get _hasConversation => _messages.any((m) => m.isUser);

  List<String> get _suggestions => [
    AppLocalizations.s(context)['aiQuickAddItem'],
    AppLocalizations.s(context)['aiQuickAddTransaction'],
    AppLocalizations.s(context)['aiQuickPlan'],
    AppLocalizations.s(context)['aiQuickWithdrawals'],
    AppLocalizations.s(context)['aiQuickMonth'],
    AppLocalizations.s(context)['aiQuickBalances'],
    AppLocalizations.s(context)['aiQuickRecurring'],
    if (_messages.any((m) => m.statistics != null))
      AppLocalizations.s(context)['aiQuestionCompare'],
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _soundLevels = _speech.levels.listen(_audioLevel.update);
    _recorder.amplitude.addListener(_recordAmplitude);
    _recorder.addListener(_recordPhaseChanged);
    _readAloud.speaking.addListener(_playbackChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final l = AppLocalizations.s(context);
      context.read<AIChatCubit>().greet(l['aiWelcome']);
    });
  }

  /// ينقل قياس التسجيل الحقيقي للرسم دون إعادة بناء قائمة المحادثة.
  void _recordAmplitude() => _audioLevel.update(_recorder.amplitude.value);

  /// حد المدة أو انتهاء الميكروفون يحول التسجيل إلى معاينة، دون إرساله تلقائيًا.
  void _recordPhaseChanged() {
    if (!mounted || !_rawVoice || _transcribing) return;
    if (_recorder.phase == VoiceRecordingPhase.preview) {
      setState(() {
        _listening = false;
        _startingVoice = false;
        _voiceLocked = true;
        _pausedVoice = true;
        _previewVoice = true;
      });
    } else if (_recorder.phase == VoiceRecordingPhase.failed) {
      setState(() {
        _listening = false;
        _startingVoice = false;
        _voiceLocked = false;
      });
    }
  }

  void _clipPlayback(bool playing) {
    if (mounted) setState(() => _clipPlaying = playing);
  }

  void _playbackChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _voiceGeneration++;
    _holdTimer?.cancel();
    unawaited(_speech.cancel());
    unawaited(_soundLevels?.cancel());
    _recorder.dispose();
    _readAloud.dispose();
    _audioLevel.dispose();
    _inputController.dispose();
    _chatScroll.dispose();
    super.dispose();
  }

  Future<void> _sendMessage(String text, {AssistantVoiceClip? voice}) async {
    final cubit = context.read<AIChatCubit>();
    if (!cubit.state.enabled || cubit.state.typing || text.trim().isEmpty) {
      return;
    }
    final conversation = cubit.conversationId;
    await _cancelVoice();
    if (!mounted ||
        cubit.conversationId != conversation ||
        !cubit.state.enabled) {
      return;
    }
    _inputController.clear();
    await cubit.send(
      text,
      errorText: AppLocalizations.s(context)['aiError'],
      arabic: AppLocalizations.s(context).isArabic,
      voice: voice,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_cancelVoice());
      unawaited(_readAloud.stop());
    }
  }

  Future<void> _cancelVoice() async {
    _holdTimer?.cancel();
    _voicePointer = null;
    _voiceGeneration++;
    if (mounted &&
        (_listening || _startingVoice || _finishingVoice || _voiceLocked)) {
      setState(() {
        _listening = false;
        _startingVoice = false;
        _voiceLocked = false;
        _finishingVoice = false;
        _pausedVoice = false;
        _previewVoice = false;
        _transcribing = false;
      });
    }
    await _speech.cancel();
    await _recorder.discard();
    _voiceElapsed.stop();
    _audioLevel.update(0);
  }

  Future<void> _beginVoice() async {
    if (_rawVoice) {
      await _beginRawVoice();
      return;
    }
    if (_listening ||
        _startingVoice ||
        _finishingVoice ||
        !context.read<AIChatCubit>().state.enabled ||
        _isTyping) {
      return;
    }
    final generation = ++_voiceGeneration;
    await _readAloud.stop();
    if (!mounted || generation != _voiceGeneration) return;
    FocusScope.of(context).unfocus();
    final conversation = context.read<AIChatCubit>().conversationId;
    final l = AppLocalizations.s(context);
    final language = l.locale.languageCode;
    var spokenWords = '';
    var submitted = false;
    final prefix = _inputController.text.trim();
    final resuming = _pausedVoice;
    if (!resuming) _voiceDraft = _inputController.text;
    bool active() =>
        mounted &&
        generation == _voiceGeneration &&
        context.read<AIChatCubit>().conversationId == conversation &&
        context.read<AIChatCubit>().state.enabled;
    void failed([
      AssistantSpeechFailure failure = AssistantSpeechFailure.unavailable,
    ]) {
      if (!active()) return;
      _voiceGeneration++;
      _voiceElapsed.stop();
      unawaited(_speech.cancel());
      setState(() {
        _listening = false;
        _startingVoice = false;
        _voiceLocked = false;
        _finishingVoice = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            l[switch (failure) {
              AssistantSpeechFailure.permission => 'aiVoicePermissionDenied',
              AssistantSpeechFailure.language => 'aiVoiceLanguageUnavailable',
              AssistantSpeechFailure.network => 'aiVoiceNetworkError',
              AssistantSpeechFailure.busy => 'aiVoiceBusy',
              AssistantSpeechFailure.noSpeech => 'aiVoiceNoSpeech',
              AssistantSpeechFailure.audio => 'aiVoiceAudioUnavailable',
              AssistantSpeechFailure.timeout => 'aiVoiceStartTimeout',
              AssistantSpeechFailure.tooLong => 'aiVoiceTooLong',
              AssistantSpeechFailure.unavailable => 'aiVoiceUnavailable',
            }],
          ),
        ),
      );
    }

    if (!resuming) _voiceElapsed.reset();
    _voiceElapsed.start();
    setState(() {
      _startingVoice = true;
      _pausedVoice = false;
      _previewVoice = false;
    });
    try {
      await _speech.start(
        language: language,
        onText: (words) {
          if (!active() || submitted) return;
          spokenWords = words.trim();
          final text = [if (prefix.isNotEmpty) prefix, words].join(' ');
          if (text.length > 2000) {
            failed(AssistantSpeechFailure.tooLong);
            return;
          }
          _inputController.value = TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
          );
        },
        onDone: () {
          if (!active() || submitted) return;
          submitted = true;
          _voiceElapsed.stop();
          if (_previewVoice) {
            setState(() {
              _listening = false;
              _startingVoice = false;
              _finishingVoice = false;
              _pausedVoice = true;
            });
            return;
          }
          setState(() {
            _listening = false;
            _startingVoice = false;
            _voiceLocked = false;
            _finishingVoice = false;
          });
          if (spokenWords.isNotEmpty || resuming) {
            unawaited(_sendMessage(_inputController.text));
          }
        },
        onError: failed,
      );
      if (active() && _startingVoice) {
        setState(() {
          _startingVoice = false;
          _listening = true;
        });
      }
    } on AssistantSpeechException catch (error) {
      failed(error.failure);
    } catch (_) {
      failed();
    }
  }

  /// تسجيل ملف فعلي اختياري؛ لا يعمل بالتوازي مع محرك الإملاء.
  Future<void> _beginRawVoice() async {
    if (_startingVoice ||
        _listening ||
        _transcribing ||
        _isTyping ||
        !context.read<AIChatCubit>().state.enabled) {
      return;
    }
    final generation = ++_voiceGeneration;
    _voiceDraft = _inputController.text;
    FocusScope.of(context).unfocus();
    await _readAloud.stop();
    setState(() {
      _startingVoice = true;
      _previewVoice = false;
      _pausedVoice = false;
    });
    try {
      await _recorder.start();
      if (!mounted || generation != _voiceGeneration) return;
      setState(() {
        _startingVoice = false;
        _listening = true;
      });
    } catch (error) {
      if (!mounted || generation != _voiceGeneration) return;
      setState(() {
        _startingVoice = false;
        _voiceLocked = false;
      });
      _notice(
        error is StateError && error.message == 'microphone_permission'
            ? 'aiVoicePermissionDenied'
            : 'aiVoiceUnavailable',
      );
    }
  }

  /// المعاينة محلية؛ التفريغ والإرسال لا يبدآن إلا بعد إرسال التسجيل.
  Future<void> _previewRecording() async {
    if (_rawVoice) {
      final clip = await _recorder.finish();
      if (!mounted || clip == null) return;
      setState(() {
        _listening = false;
        _previewVoice = true;
        _pausedVoice = true;
      });
    } else {
      _previewVoice = true;
      await _speech.stop();
    }
  }

  /// الإيقاف المؤقت يحافظ على التسجيل، والإملاء يُكمل النص الموجود عند استئنافه.
  Future<void> _pauseRecording() async {
    if (_rawVoice) {
      if (_pausedVoice) {
        await _recorder.resume();
      } else {
        await _recorder.pause();
      }
      if (mounted) {
        setState(() {
          _pausedVoice = !_pausedVoice;
          _listening = !_pausedVoice;
        });
      }
    } else if (_pausedVoice) {
      await _beginVoice();
    } else {
      await _previewRecording();
    }
  }

  /// يحمي نتائج التفريغ المتأخرة بعد الإلغاء أو تبديل الحساب أو المحادثة.
  Future<void> _sendRawVoice() async {
    if (_transcribing) return;
    final generation = _voiceGeneration;
    final cubit = context.read<AIChatCubit>();
    final conversation = cubit.conversationId;
    setState(() {
      _finishingVoice = true;
      _transcribing = true;
    });
    try {
      final clip = await _recorder.finish();
      if (!mounted || generation != _voiceGeneration) return;
      if (clip == null) {
        await _cancelVoice();
        if (mounted) _notice('aiVoiceNoSpeech');
        return;
      }
      final transcript = await cubit.transcribe(
        clip,
        arabic: AppLocalizations.s(context).isArabic,
      );
      if (!mounted ||
          generation != _voiceGeneration ||
          conversation != cubit.conversationId) {
        return;
      }
      final text = [
        _inputController.text.trim(),
        transcript,
      ].where((part) => part.isNotEmpty).join('\n');
      if (text.length > 2000) {
        throw const FormatException('Voice request too long');
      }
      _inputController.text = text;
      setState(() {
        _transcribing = false;
        _finishingVoice = false;
      });
      await _sendMessage(text, voice: clip);
    } catch (_) {
      if (!mounted || generation != _voiceGeneration) return;
      setState(() {
        _finishingVoice = false;
        _transcribing = false;
        _listening = false;
        _previewVoice = true;
        _voiceLocked = true;
      });
      _notice('aiTranscriptionError');
    }
  }

  /// إشعارات مترجمة دون تسجيل نص المحادثة أو بيانات المستخدم.
  void _notice(String key) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(AppLocalizations.s(context)[key])));

  /// اختيار الإملاء أو تسجيل قابل للتشغيل، أو إرفاق نص يراجعه المستخدم قبل الإرسال.
  Future<void> _showAttachments() async {
    final l = AppLocalizations.s(context);
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.keyboard_voice_outlined),
              title: Text(l['aiDictation']),
              subtitle: Text(l['aiDictationHint']),
              trailing: !_rawVoice ? const Icon(Icons.check_rounded) : null,
              onTap: () => Navigator.pop(sheet, 'dictation'),
            ),
            ListTile(
              leading: const Icon(Icons.multitrack_audio_rounded),
              title: Text(l['aiVoiceNote']),
              subtitle: Text(l['aiVoiceNoteHint']),
              trailing: _rawVoice ? const Icon(Icons.check_rounded) : null,
              onTap: () => Navigator.pop(sheet, 'voice'),
            ),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: Text(l['aiAttachText']),
              subtitle: Text(l['aiAttachTextHint']),
              onTap: () => Navigator.pop(sheet, 'text'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice != 'text') {
      setState(() => _rawVoice = choice == 'voice');
      return;
    }
    final cubit = context.read<AIChatCubit>();
    final conversation = cubit.conversationId;
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['txt', 'csv'],
      );
      if (!mounted ||
          cubit.conversationId != conversation ||
          !cubit.state.enabled ||
          picked.isEmpty) {
        return;
      }
      final file = picked.single;
      if ((file.lengthSync() ?? 0) > 8000) {
        _notice('aiAttachmentTooLarge');
        return;
      }
      final buffer = BytesBuilder(copy: false);
      await for (final chunk in file.readAsByteStream()) {
        if (buffer.length + chunk.length > 8000) {
          if (mounted) _notice('aiAttachmentTooLarge');
          return;
        }
        buffer.add(chunk);
      }
      if (!mounted ||
          cubit.conversationId != conversation ||
          !cubit.state.enabled) {
        return;
      }
      final content = utf8.decode(buffer.takeBytes()).trim();
      final text = [
        _inputController.text.trim(),
        content,
      ].where((s) => s.isNotEmpty).join('\n');
      if (text.length > 2000) {
        _notice('aiAttachmentTooLarge');
        return;
      }
      _inputController.text = text;
      _notice('aiAttachmentReady');
    } catch (_) {
      if (mounted) _notice('aiAttachmentError');
    }
  }

  /// النسخ والقراءة وإعادة الطلب لا تتجاوز مراجعة أي عملية مالية.
  Widget _messageActions(ChatMessage message, int index) {
    final l = AppLocalizations.s(context);
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 30, bottom: 12),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          IconButton(
            tooltip: l['aiCopy'],
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: message.text));
              if (mounted) _notice('aiCopied');
            },
            icon: const Icon(Icons.copy_outlined, size: 16),
          ),
          IconButton(
            tooltip: l[_readAloud.speaking.value ? 'aiStop' : 'aiReadAloud'],
            onPressed: () async {
              try {
                if (_readAloud.speaking.value) {
                  await _readAloud.stop();
                } else {
                  await _cancelVoice();
                  await _readAloud.speak(message.text, arabic: l.isArabic);
                }
              } catch (_) {
                if (mounted) _notice('aiPlaybackError');
              }
            },
            icon: Icon(
              _readAloud.speaking.value
                  ? Icons.stop_circle_outlined
                  : Icons.volume_up_outlined,
              size: 18,
            ),
          ),
          if (index == _messages.length - 1)
            TextButton.icon(
              onPressed: _isTyping
                  ? null
                  : () => context.read<AIChatCubit>().regenerate(
                      errorText: l['aiError'],
                      arabic: l.isArabic,
                    ),
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: Text(
                l['aiRegenerate'],
                style: const TextStyle(fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }

  /// عنوان مستقل للسجل؛ لا يغيّر السؤال أو بيانات العمليات السابقة.
  Future<void> _renameConversation(AssistantConversation row) async {
    final l = AppLocalizations.s(context);
    final input = TextEditingController(text: row.title);
    final title = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l['aiRename']),
        content: TextField(controller: input, maxLength: 80, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(l['cancel']),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, input.text),
            child: Text(l['save']),
          ),
        ],
      ),
    );
    // يبقى المتحكم حيًا حتى تنتهي حركة غلق نافذة الإدخال.
    Future<void>.delayed(const Duration(milliseconds: 400), input.dispose);
    if (!mounted || title == null) return;
    try {
      await context.read<AIChatCubit>().renameConversation(row.id, title);
    } catch (_) {
      if (mounted) _notice('aiHistoryError');
    }
  }

  Future<void> _setCloudEnabled(bool enabled) async {
    if (_updatingConsent) return;
    final cubit = context.read<AIChatCubit>();
    final l = AppLocalizations.s(context);
    setState(() => _updatingConsent = true);
    try {
      if (enabled) {
        await cubit.enable();
      } else {
        await _cancelVoice();
        await cubit.disable();
        cubit.greet(l['aiWelcome']);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l['aiConsentSaveError'])));
      }
    } finally {
      if (mounted) setState(() => _updatingConsent = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AIChatCubit>().state;
    final conversationId = context.read<AIChatCubit>().conversationId;
    if (_lastConversationId != conversationId ||
        _lastMessageCount != state.messages.length ||
        _lastTyping != state.typing) {
      if (_lastConversationId != null &&
          _lastConversationId != conversationId) {
        _holdTimer?.cancel();
        _voicePointer = null;
        _voiceGeneration++;
        unawaited(_speech.cancel());
        unawaited(_recorder.discard());
        unawaited(_readAloud.stop());
        _listening = false;
        _startingVoice = false;
        _voiceLocked = false;
        _finishingVoice = false;
        _pausedVoice = false;
        _previewVoice = false;
        _transcribing = false;
        _clipPlaying = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              context.read<AIChatCubit>().conversationId == conversationId) {
            _inputController.clear();
          }
        });
      }
      _lastMessageCount = state.messages.length;
      _lastConversationId = conversationId;
      _lastTyping = state.typing;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _chatScroll.hasClients) _chatScroll.jumpTo(0);
      });
    }
    final l = AppLocalizations.s(context);
    final mascotState = resolveMascotState(
      enabled: state.enabled,
      listening: _listening || _startingVoice || _pausedVoice,
      locked: _voiceLocked,
      thinking: state.typing || _transcribing,
      analyzing: state.typing && state.workStage != ChatWorkStage.thinking,
      speaking: _readAloud.speaking.value || _clipPlaying,
      error: state.failed,
      saved: state.messages.any(
        (m) => m.actionStatus == ChatActionStatus.completed,
      ),
    );
    final status = _transcribing
        ? l['aiTranscribing']
        : _finishingVoice
        ? l['aiVoiceFinishing']
        : switch (mascotState) {
            MascotState.offline => l['aiStatusOffline'],
            MascotState.listening => l['aiVoiceHoldListening'],
            MascotState.recordingLocked =>
              l[_pausedVoice ? 'aiVoicePaused' : 'aiVoiceLocked'],
            MascotState.thinking => l['aiStatusThinking'],
            MascotState.analyzing =>
              l[state.workStage == ChatWorkStage.generatingImage
                  ? 'aiGeneratingItemImage'
                  : 'aiSavingChanges'],
            MascotState.speaking => l['aiStatusSpeaking'],
            MascotState.error => l['aiStatusError'],
            _ => l[_rawVoice ? 'aiStatusVoiceNote' : 'aiStatusReady'],
          };
    // إعادة التخطيط بسبب الكيبورد تعيد استخدام نفس الشجرة الثابتة للمحادثة والهيدر.
    final header = _buildHeader(compact: true);
    final conversation = _buildChatArea();
    final suggestions = _buildSuggestions();
    final consent = _buildConsent();
    return Scaffold(
      backgroundColor: context.fc.background,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final height = constraints.maxHeight;
            final compact =
                height < 600 ||
                MediaQuery.textScalerOf(context).scale(14) > 20 && height < 800;
            final inputLines =
                ((height * .23 - 24) /
                        MediaQuery.textScalerOf(context).scale(21))
                    .floor()
                    .clamp(1, 8);
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: Padding(
                  padding: FloosyDesign.horizontalPadding(
                    context,
                  ).copyWith(top: compact ? 4 : 12, bottom: 8),
                  child: Column(
                    children: [
                      header,
                      if (!compact)
                        Padding(
                          padding: const EdgeInsets.only(top: 6, bottom: 2),
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: Text(
                              l['aiHelp'],
                              style: TextStyle(
                                fontSize: 12,
                                color: context.fc.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: !state.enabled && _hasConversation
                            ? Column(
                                children: [
                                  Flexible(child: consent),
                                  Expanded(child: conversation),
                                ],
                              )
                            : !state.enabled
                            ? Align(
                                alignment: Alignment.topCenter,
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxHeight: (height * .45).clamp(
                                      160.0,
                                      280.0,
                                    ),
                                  ),
                                  child: consent,
                                ),
                              )
                            : conversation,
                      ),
                      if (!compact && state.enabled) suggestions,
                      ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: height * .4),
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              FloosyMascot(
                                state: mascotState,
                                audioLevel: _audioLevel,
                                height: compact
                                    ? 46
                                    : _hasConversation
                                    ? 64
                                    : 108,
                                semanticLabel: l['aiMascotLabel'],
                              ),
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text(
                                  status,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 10,
                                    height: 1.4,
                                    color: context.fc.textSecondary,
                                  ),
                                ),
                              ),
                              if (_listening ||
                                  _startingVoice ||
                                  _voiceLocked ||
                                  _pausedVoice ||
                                  _finishingVoice)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: VoiceRecordingOverlay(
                                    locked: _voiceLocked,
                                    paused: _pausedVoice,
                                    finishing:
                                        _finishingVoice ||
                                        _previewVoice && _rawVoice,
                                    elapsed: _rawVoice
                                        ? _recorder.elapsed
                                        : _voiceElapsed,
                                    amplitude: _audioLevel,
                                    pause: () => unawaited(_pauseRecording()),
                                    preview: () =>
                                        unawaited(_previewRecording()),
                                    discard: _discardVoice,
                                  ),
                                ),
                              if (_rawVoice &&
                                  _previewVoice &&
                                  _recorder.clip != null)
                                VoiceMessageBubble(
                                  key: ObjectKey(_recorder.clip),
                                  clip: _recorder.clip!,
                                  onPlaying: _clipPlayback,
                                  onLevel: _audioLevel.update,
                                ),
                            ],
                          ),
                        ),
                      ),
                      _buildInput(maxLines: inputLines),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Opens history without rebuilding or reloading the active conversation.
  Future<void> _showHistory() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => AIHistorySheet(
      cubit: context.read<AIChatCubit>(),
      rename: _renameConversation,
    ),
  );

  Widget _buildHeader({required bool compact}) {
    final l = AppLocalizations.s(context);
    final cloudEnabled = context.read<AIChatCubit>().state.enabled;
    return Column(
      children: [
        Row(
          children: [
            const FloosyAIAvatar(size: 36),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l['aiHello'],
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: context.fc.textPrimary,
                ),
              ),
            ),
            IconButton(
              constraints: const BoxConstraints.tightFor(width: 36, height: 40),
              padding: const EdgeInsets.all(6),
              tooltip: l['aiHistory'],
              icon: const Icon(Icons.history_rounded),
              onPressed: _isTyping ? null : _showHistory,
            ),
            IconButton(
              constraints: const BoxConstraints.tightFor(width: 36, height: 40),
              padding: const EdgeInsets.all(6),
              tooltip: l['aiNewConversation'],
              icon: const Icon(Icons.add_comment_outlined),
              onPressed: _isTyping
                  ? null
                  : () => context.read<AIChatCubit>().newConversation(
                      l['aiWelcome'],
                    ),
            ),
            IconButton(
              constraints: const BoxConstraints.tightFor(width: 36, height: 40),
              padding: const EdgeInsets.all(6),
              tooltip: l[cloudEnabled ? 'aiDisableCloud' : 'aiEnableCloud'],
              icon: Container(
                padding: const EdgeInsets.all(3),
                decoration: cloudEnabled
                    ? BoxDecoration(
                        shape: BoxShape.circle,
                        color: FloosyDesign.primaryPurple.withValues(
                          alpha: .16,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: FloosyDesign.primaryPurple.withValues(
                              alpha: .2,
                            ),
                            blurRadius: 10,
                          ),
                        ],
                      )
                    : null,
                child: Icon(
                  cloudEnabled
                      ? Icons.cloud_done_rounded
                      : Icons.cloud_off_outlined,
                  size: 22,
                  color: cloudEnabled
                      ? FloosyDesign.primaryPurple
                      : context.fc.textMuted,
                ),
              ),
              onPressed: _isTyping || _updatingConsent || !cloudEnabled
                  ? null
                  : () => _setCloudEnabled(false),
            ),
          ],
        ),
        if (!compact) ...[
          const SizedBox(height: 6),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              l['aiHelp'],
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                color: context.fc.textSecondary,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildChatArea() {
    if (!_hasConversation) return AIWelcomeContent(onQuestion: _askSuggestion);
    if (_messages.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.chat_bubble_outline,
              size: 48,
              color: context.fc.textMuted,
            ),
            const SizedBox(height: 12),
            Text(
              AppLocalizations.s(context)['aiAsk'],
              style: TextStyle(color: context.fc.textMuted),
            ),
          ],
        ),
      );
    }
    return ListView.builder(
      controller: _chatScroll,
      reverse: true,
      itemCount: _messages.length + (_isTyping ? 1 : 0),
      itemBuilder: (_, i) {
        if (_isTyping && i == 0) {
          return const AITypingIndicator();
        }
        final msgIndex = _isTyping ? i - 1 : i;
        if (msgIndex < 0 || msgIndex >= _messages.length) {
          return const SizedBox();
        }
        final msg = _messages[_messages.length - 1 - msgIndex];
        final index = _messages.length - 1 - msgIndex;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (msg.voice != null)
              VoiceMessageBubble(
                key: ObjectKey(msg),
                clip: msg.voice!,
                transcript: msg.text,
                onPlaying: _clipPlayback,
                onLevel: _audioLevel.update,
              ),
            if (msg.voice == null)
              AIMessageBubble(text: msg.text, isUser: msg.isUser),
            if (msg.statistics != null)
              AssistantStatisticsCard(statistics: msg.statistics!),
            if (msg.recent != null)
              AssistantRecentTransactionsCard(rows: msg.recent!),
            if (msg.action != null)
              AssistantActionCard(
                message: msg,
                busy: _isTyping,
                confirm: () => context.read<AIChatCubit>().confirm(
                  index,
                  arabic: AppLocalizations.s(context).isArabic,
                ),
                reject: () => context.read<AIChatCubit>().reject(index),
              ),
            if (!msg.isUser &&
                (msg.includeInHistory ||
                    index == _messages.length - 1 &&
                        context.read<AIChatCubit>().state.failed) &&
                msg.action == null)
              _messageActions(msg, index),
          ],
        );
      },
    );
  }

  /// Follow-up questions reuse the existing financial workflow.
  Widget _buildSuggestions() =>
      AISuggestionList(questions: _suggestions, onQuestion: _askSuggestion);

  void _askSuggestion(String text) {
    if (!context.read<AIChatCubit>().state.enabled) {
      _notice('aiStatusOffline');
      return;
    }
    unawaited(_sendMessage(text));
  }

  Future<void> _finishVoice() async {
    if (_startingVoice && !_listening) {
      await _cancelVoice();
      return;
    }
    if (_rawVoice) {
      await _sendRawVoice();
      return;
    }
    if (_pausedVoice) {
      final text = _inputController.text;
      await _sendMessage(text);
      return;
    }
    if ((!_listening && !_startingVoice) || _finishingVoice) return;
    if (_startingVoice && !_listening) {
      await _cancelVoice();
      return;
    }
    setState(() => _finishingVoice = true);
    await _speech.stop();
  }

  void _discardVoice() {
    if (!_listening &&
        !_startingVoice &&
        !_finishingVoice &&
        !_voiceLocked &&
        !_previewVoice) {
      return;
    }
    final draft = _voiceDraft;
    unawaited(_cancelVoice());
    if (draft != null) _inputController.text = draft;
  }

  Widget _buildVoiceButton() {
    final l = AppLocalizations.s(context);
    final enabled = context.read<AIChatCubit>().state.enabled && !_isTyping;
    final recording = _listening || _startingVoice;
    return Tooltip(
      message: l[_voiceLocked ? 'aiVoiceSend' : 'aiVoiceStart'],
      child: Semantics(
        button: true,
        label: l['aiVoiceStart'],
        onLongPress: enabled && !recording && !_finishingVoice
            ? () {
                setState(() => _voiceLocked = true);
                unawaited(_beginVoice());
              }
            : null,
        onTap: !enabled || _finishingVoice
            ? null
            : _voiceLocked
            ? () => unawaited(_finishVoice())
            : () {
                setState(() => _voiceLocked = true);
                unawaited(_beginVoice());
              },
        child: Listener(
          key: const ValueKey('assistant-voice-button'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: (event) {
            if (!enabled || _finishingVoice) return;
            if (_voiceLocked) {
              unawaited(_finishVoice());
              return;
            }
            if (recording || _voicePointer != null) return;
            _voicePointer = event.pointer;
            _voicePointerOrigin = event.position;
            _holdTimer?.cancel();
            _holdTimer = Timer(const Duration(milliseconds: 220), () {
              if (mounted && _voicePointer == event.pointer) {
                unawaited(_beginVoice());
              }
            });
          },
          onPointerMove: (event) {
            if (_voicePointer == event.pointer &&
                (_listening || _startingVoice) &&
                !_voiceLocked) {
              final delta = event.position.dx - _voicePointerOrigin!.dx;
              final cancelDirection =
                  Directionality.of(context) == TextDirection.rtl ? -1 : 1;
              if (delta * cancelDirection > 72) {
                _voicePointer = null;
                _discardVoice();
                return;
              }
            }
            if (_voicePointer == event.pointer &&
                (_listening || _startingVoice) &&
                !_voiceLocked &&
                event.position.dy - _voicePointerOrigin!.dy < -56) {
              setState(() => _voiceLocked = true);
            }
          },
          onPointerUp: (event) {
            if (_voicePointer != event.pointer) return;
            _holdTimer?.cancel();
            _voicePointer = null;
            if (!_voiceLocked) unawaited(_finishVoice());
          },
          onPointerCancel: (event) {
            if (_voicePointer != event.pointer) return;
            _holdTimer?.cancel();
            _voicePointer = null;
            _discardVoice();
          },
          child: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: recording
                  ? FloosyDesign.negative
                  : context.fc.primarySurface,
              border: Border.all(color: context.fc.borderSubtle),
            ),
            child: Icon(
              _voiceLocked ? Icons.lock_rounded : Icons.mic_none_rounded,
              color: !enabled
                  ? context.fc.textMuted
                  : recording
                  ? Colors.white
                  : context.fc.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInput({required int maxLines}) => AIChatComposer(
    controller: _inputController,
    microphone: _buildVoiceButton(),
    enabled: context.read<AIChatCubit>().state.enabled,
    recording: _listening || _startingVoice,
    finishing: _finishingVoice,
    busy: _isTyping,
    maxLines: maxLines,
    send: () {
      if (_rawVoice && (_voiceLocked || _listening || _previewVoice)) {
        unawaited(_sendRawVoice());
      } else if (_voiceLocked) {
        unawaited(_finishVoice());
      } else if (!_listening && !_startingVoice) {
        unawaited(_sendMessage(_inputController.text));
      }
    },
    attach: () => unawaited(_showAttachments()),
    stop: context.read<AIChatCubit>().stopReply,
    onChanged: (_) {
      if (!_listening && !_startingVoice && !_finishingVoice) {
        _voiceGeneration++;
        unawaited(_speech.cancel());
      }
    },
  );

  Widget _buildConsent() {
    final l = AppLocalizations.s(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Text(
                  l['aiCloudDisclosure'],
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _updatingConsent ? null : () => _setCloudEnabled(true),
              child: Text(l['aiEnableCloud']),
            ),
          ],
        ),
      ),
    );
  }
}
