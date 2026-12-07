import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/collected_question.dart';
import '../../services/app_settings.dart';
import '../../services/collection_store.dart';
import '../../services/device_link.dart';
import '../../services/layout_ocr_service.dart';
import '../../services/question_extractor.dart';
import '../../services/wake_gesture_service.dart';
import '../../services/windows_capture_service.dart';
import '../../ui/components/iris_ui.dart';
import '../../ui/theme/living_flow_theme.dart';

class WindowsCollectorScreen extends StatefulWidget {
  const WindowsCollectorScreen({super.key});

  @override
  State<WindowsCollectorScreen> createState() => WindowsCollectorScreenState();
}

class WindowsCollectorScreenState extends State<WindowsCollectorScreen> {
  static const _defaultTags = ['Quiz', 'MCQ', 'Lecture', 'Formula', 'Review'];

  final _captureService = WindowsCaptureService();
  final _ocrService = LayoutOcrService();

  final _questionController = TextEditingController();
  final _answerController = TextEditingController();

  bool _busy = false;
  String _status =
      'Drag a region, launch Spotlight Sweep, or hold Ctrl + wiggle anywhere to capture without stealing page focus.';
  CapturedImageAsset? _lastAsset;
  ExtractedQuestionDraft? _draft;
  String _ocrEngineUsed = '';
  String _selectedTag = 'Quiz';

  bool get _isWindows => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  bool get _isDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);

  @override
  void dispose() {
    _questionController.dispose();
    _answerController.dispose();
    super.dispose();
  }

  /// Public trigger used by desktop header / overview quick buttons.
  Future<void> triggerRegionCapture() async {
    if (_busy || !_isDesktop) return;
    final settings = AppSettings.instance;
    await _runCapturePipeline(
      () => _captureService.captureRegionInteractive(
        hoverDelaySeconds: 0,
        preprocessForNoise: settings.noiseAwarePreprocessing,
        hideWindowDuringSelect: settings.autoHideOnRegionSelect,
      ),
      'Drag box over screen region…',
    );
  }

  Future<void> _runCapturePipeline(
    Future<CapturedImageAsset?> Function() acquire,
    String busyLabel,
  ) async {
    setState(() {
      _busy = true;
      _status = busyLabel;
    });
    DeviceLink.instance.pulseNotice(
      title: busyLabel,
      subtitle: 'Acquiring region…',
      isBusy: true,
    );

    try {
      final asset = await acquire();
      if (asset == null) {
        DeviceLink.instance.clearNotice();
        if (mounted) {
          setState(() {
            _busy = false;
            _status = 'Capture cancelled or no image available.';
          });
        }
        return;
      }

      if (mounted) {
        setState(() => _status = 'Running layout-aware OCR & MCQ analysis…');
      }
      final ocr = await _ocrService.recognize(asset.ocrInputPath);
      final extracted = QuestionExtractor.extract(ocr);

      _lastAsset = asset;
      _draft = extracted;
      _ocrEngineUsed = ocr.engine;
      _questionController.text = extracted.questionText;
      _answerController.text = extracted.visibleAnswer ?? '';

      DeviceLink.instance.pulseNotice(
        title: 'OCR ${(extracted.ocrConfidence * 100).round()}%',
        subtitle: extracted.options.isNotEmpty
            ? '${extracted.options.length} options detected'
            : extracted.processingStatus.name,
      );

      if (_isWindows && AppSettings.instance.aiPopupEnabled) {
        await DeviceLink.instance.showAiPopupForCapture(
          pngPath: asset.originalPath,
          ocrText: extracted.questionText,
        );
      }

      if (mounted) {
        setState(() {
          _busy = false;
          _status =
              'Analyzed with ${ocr.engine}${asset.preprocessed ? ' (2× cleaned)' : ''}. Review and dispatch to mobile.';
        });
      }
    } catch (e) {
      DeviceLink.instance.clearNotice();
      if (mounted) {
        setState(() {
          _busy = false;
          _status = e.toString().replaceFirst('Bad state: ', '');
        });
      }
    }
  }

  Future<void> _pasteTextManually() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final text = clip?.text?.trim() ?? '';
    if (text.isEmpty) {
      setState(() => _status = 'Clipboard does not contain plain text.');
      return;
    }
    final ocr = LayoutOcrResult(
      fullText: text,
      lines: const [],
      averageConfidence: 1.0,
      lowConfidenceWords: const [],
      engine: 'Clipboard text',
    );
    final extracted = QuestionExtractor.extract(ocr);
    setState(() {
      _lastAsset = null;
      _draft = extracted;
      _ocrEngineUsed = ocr.engine;
      _questionController.text = extracted.questionText;
      _answerController.text = extracted.visibleAnswer ?? '';
      _status = 'Parsed clipboard text. Review before sending.';
    });
  }

  Future<void> _saveAndDispatch() async {
    final stem = _questionController.text.trim();
    final draft = _draft;
    if (stem.isEmpty && _lastAsset == null) {
      setState(() => _status = 'Capture a region or paste text before saving.');
      return;
    }

    final session = await CollectionStore.instance.ensureActiveSession();
    DeviceLink.instance.broadcastSession(session);

    final editedAnswer = _answerController.text.trim();
    final AnswerProvenance provenance;
    if (editedAnswer.isEmpty) {
      provenance = AnswerProvenance.none;
    } else if (draft != null &&
        draft.visibleAnswer != null &&
        editedAnswer == draft.visibleAnswer!.trim()) {
      provenance = AnswerProvenance.sourceVisible;
    } else {
      provenance = AnswerProvenance.userCorrected;
    }

    final question = CollectedQuestion.create(
      sessionId: session.id,
      originalImagePath: _lastAsset?.originalPath,
      originalImageBase64: _lastAsset?.originalBase64,
      questionText: draft?.questionText ?? stem,
      rawOcrText: draft?.rawOcrText ?? stem,
      questionType: draft?.questionType ?? QuestionType.shortAnswer,
      options: draft?.options ?? const [],
      visibleAnswer: provenance == AnswerProvenance.sourceVisible
          ? editedAnswer
          : draft?.visibleAnswer,
      answerProvenance: provenance,
      ocrConfidence: draft?.ocrConfidence ?? 1.0,
      processingStatus: draft?.processingStatus ?? ProcessingStatus.complete,
      ocrEngine: _ocrEngineUsed.isEmpty ? 'Windows OCR' : _ocrEngineUsed,
      captureMethod: _lastAsset?.captureMethod ?? 'clipboard-text',
      reviewNotes: draft?.reviewNotes ?? const [],
      tags: [_selectedTag],
    ).copyWith(
      userCorrectedQuestion:
          (draft != null && stem != draft.questionText) ? stem : null,
      userCorrectedAnswer:
          provenance == AnswerProvenance.userCorrected ? editedAnswer : null,
    );

    await CollectionStore.instance.upsertQuestion(question);
    final sent = await DeviceLink.instance.dispatchQuestion(question);

    _questionController.clear();
    _answerController.clear();
    if (mounted) {
      setState(() {
        _lastAsset = null;
        _draft = null;
        _ocrEngineUsed = '';
        _status = sent
            ? 'Captured & streamed to mobile companion.'
            : 'Saved locally & queued — will auto-sync when mobile connects.';
      });
    }
  }

  Future<void> _promptNewSession() async {
    final ctrl = TextEditingController();
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Start collection session'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'e.g. Calculus Midterm Review',
          ),
        ),
        actions: [
          IrisButton(
            label: 'Cancel',
            variant: IrisButtonVariant.ghost,
            size: IrisButtonSize.sm,
            onPressed: () => Navigator.of(ctx).pop(),
          ),
          IrisButton(
            label: 'Start Session',
            size: IrisButtonSize.sm,
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
          ),
        ],
      ),
    );
    if (title != null && title.isNotEmpty) {
      final session = await CollectionStore.instance.startSession(title: title);
      DeviceLink.instance.broadcastSession(session);
      DeviceLink.instance.pulseNotice(
        title: 'Session started',
        subtitle: session.title,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final settings = AppSettings.instance;

    return AnimatedBuilder(
      animation: Listenable.merge([
        CollectionStore.instance,
        AppSettings.instance,
        DeviceLink.instance,
      ]),
      builder: (context, _) {
        final session = CollectionStore.instance.activeSession;

        return LayoutBuilder(
          builder: (context, constraints) {
            final twoPane = constraints.maxWidth >= 920;

            final leftControlsPane = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Capture Sources',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 3),
                          IrisPill(
                            label: session != null && session.isActive
                                ? session.title
                                : 'Auto-session on first capture',
                            icon: Icons.folder_outlined,
                            tone: session != null
                                ? IrisTone.accent
                                : IrisTone.neutral,
                            size: IrisPillSize.compact,
                          ),
                        ],
                      ),
                    ),
                    IrisButton(
                      label: 'New session',
                      icon: Icons.add_rounded,
                      variant: IrisButtonVariant.secondary,
                      size: IrisButtonSize.sm,
                      onPressed: _promptNewSession,
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // 2x2 Capture Tiles
                Row(
                  children: [
                    Expanded(
                      child: IrisActionCard(
                        icon: Icons.crop_free_rounded,
                        title: 'Select Region',
                        description: _isWindows
                            ? 'Non-focus box crop'
                            : (_isDesktop ? 'Desktop region crop' : 'Desktop only'),
                        tone: IrisTone.accent,
                        badge: _isDesktop ? 'Instant' : null,
                        busy: _busy,
                        onTap: _busy || !_isDesktop
                            ? null
                            : triggerRegionCapture,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: IrisActionCard(
                        icon: Icons.timer_outlined,
                        title:
                            'Hover (${settings.hoverCaptureDelaySeconds}s)',
                        description: _isWindows
                            ? 'Box, then hover'
                            : (_isDesktop ? 'Delay, then crop' : 'Desktop only'),
                        tone: IrisTone.neutral,
                        badge: '${settings.hoverCaptureDelaySeconds}s',
                        onTap: _busy || !_isDesktop
                            ? null
                            : () => _runCapturePipeline(
                                  () => _captureService.captureRegionInteractive(
                                    hoverDelaySeconds:
                                        settings.hoverCaptureDelaySeconds,
                                    preprocessForNoise:
                                        settings.noiseAwarePreprocessing,
                                    hideWindowDuringSelect:
                                        settings.autoHideOnRegionSelect,
                                  ),
                                  _isWindows
                                      ? 'Select box, then hover (${settings.hoverCaptureDelaySeconds}s)…'
                                      : 'Waiting ${settings.hoverCaptureDelaySeconds}s, then select region…',
                                ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: IrisActionCard(
                        icon: Icons.content_paste_go_rounded,
                        title: 'Clipboard Snip',
                        description: _isDesktop
                            ? 'Read image from clipboard'
                            : 'Paste text',
                        tone: IrisTone.neutral,
                        keys: _isWindows ? const ['Win', 'Shift', 'S'] : null,
                        onTap: _busy
                            ? null
                            : _isDesktop
                                ? () => _runCapturePipeline(
                                      () => _captureService
                                          .captureClipboardImage(
                                        preprocessForNoise:
                                            settings.noiseAwarePreprocessing,
                                      ),
                                      'Reading clipboard image…',
                                    )
                                : _pasteTextManually,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: IrisActionCard(
                        icon: Icons.image_search_rounded,
                        title: 'Pick Image',
                        description: 'Import & run layout OCR',
                        tone: IrisTone.neutral,
                        badge: 'File',
                        onTap: _busy
                            ? null
                            : () => _runCapturePipeline(
                                  () => _captureService.pickImageFile(
                                    preprocessForNoise:
                                        settings.noiseAwarePreprocessing,
                                  ),
                                  'Scanning selected image…',
                                ),
                      ),
                    ),
                  ],
                ),

                if (_isWindows) ...[
                  const SizedBox(height: 12),
                  IrisActionCard(
                    icon: Icons.flashlight_on_rounded,
                    title: settings.spotlightSweepSeconds <= 0
                        ? 'Noise Shield / Spotlight Sweep (Manual)'
                        : 'Noise Shield / Spotlight Sweep (${settings.spotlightSweepSeconds}s)',
                    description:
                        'Drag over static masks, sweep your cursor across, and close with Ctrl+Wiggle, Right-Click, or Done & Send.',
                    tone: IrisTone.aqua,
                    keys: const ['Shift', 'Drag'],
                    onTap: _busy
                        ? null
                        : () => _runCapturePipeline(
                              () => _captureService.captureSpotlightSweep(
                                durationSeconds: settings.spotlightSweepSeconds,
                                preprocessForNoise:
                                    settings.noiseAwarePreprocessing,
                                hideWindowDuringSelect:
                                    settings.autoHideOnRegionSelect,
                              ),
                              'Drag box, then sweep cutout across Noise Shield…',
                            ),
                  ),
                ],
                const SizedBox(height: 16),

                // Pipeline Toggles (Grouped Sunken Panel)
                IrisSurface(
                  variant: IrisSurfaceVariant.sunken,
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      if (_isWindows) ...[
                        IrisSettingRow(
                          icon: Icons.auto_awesome_rounded,
                          iconTone: settings.wakeGestureEnabled
                              ? IrisTone.aqua
                              : IrisTone.neutral,
                          title: 'Universal wiggle glow',
                          subtitle: 'Works globally, zero page focus steal',
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IrisPill(
                                label: 'Try',
                                tone: IrisTone.aqua,
                                size: IrisPillSize.compact,
                                onTap: () => WindowsWakeMonitor.instance
                                    .triggerGlowOverlay(),
                              ),
                              const SizedBox(width: 8),
                              IrisSwitch(
                                value: settings.wakeGestureEnabled,
                                onChanged: (v) async {
                                  await settings.setWakeGestureEnabled(v);
                                  await DeviceLink.instance
                                      .syncWindowsWakeBridge();
                                },
                              ),
                            ],
                          ),
                        ),
                        const IrisDivider(indent: 56),
                        IrisSettingRow(
                          icon: Icons.keyboard_command_key_rounded,
                          iconTone: settings.requireCtrlForWiggle
                              ? IrisTone.accent
                              : IrisTone.neutral,
                          title: 'Require Ctrl + wiggle',
                          subtitle: 'Must hold Ctrl during swipe/wiggle',
                          switchValue: settings.requireCtrlForWiggle,
                          onSwitchChanged: (v) async {
                            await settings.setRequireCtrlForWiggle(v);
                            await DeviceLink.instance.syncWindowsWakeBridge();
                          },
                        ),
                        const IrisDivider(indent: 56),
                        IrisSettingRow(
                          icon: Icons.visibility_off_outlined,
                          iconTone: IrisTone.neutral,
                          title: 'Auto-hide window on manual select',
                          subtitle: 'Reveals underlying page during crop',
                          switchValue: settings.autoHideOnRegionSelect,
                          onSwitchChanged: settings.setAutoHideOnRegionSelect,
                        ),
                        const IrisDivider(indent: 56),
                      ],
                      IrisSettingRow(
                        icon: Icons.auto_fix_high_rounded,
                        iconTone: IrisTone.accent,
                        title: 'Noise-aware 2× OCR cleanup',
                        subtitle: 'Bicubic upscale + contrast cleanup',
                        switchValue: settings.noiseAwarePreprocessing,
                        onSwitchChanged: settings.setNoiseAwarePreprocessing,
                      ),
                      if (_isWindows) ...[
                        const IrisDivider(indent: 56),
                        IrisSettingRow(
                          icon: Icons.auto_awesome_mosaic_outlined,
                          iconTone: settings.aiPopupEnabled
                              ? IrisTone.accent
                              : IrisTone.neutral,
                          title: 'Guest AI popup after capture',
                          subtitle:
                              'Non-activating corner popup (${settings.aiPopupPrompt})',
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IrisPill(
                                label: 'Open',
                                tone: IrisTone.accent,
                                size: IrisPillSize.compact,
                                onTap: () =>
                                    DeviceLink.instance.openAiPopupWindow(),
                              ),
                              const SizedBox(width: 8),
                              IrisSwitch(
                                value: settings.aiPopupEnabled,
                                onChanged: settings.setAiPopupEnabled,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                if (_busy) ...[
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      minHeight: 3,
                      color: tokens.secondaryAqua,
                      backgroundColor: tokens.surfaceSunken,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                IrisSurface(
                  variant: IrisSurfaceVariant.sunken,
                  radius: LivingFlowTokens.radiusSm,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _busy
                            ? Icons.hourglass_top_rounded
                            : Icons.info_outline_rounded,
                        size: 16,
                        color: _busy ? tokens.secondaryAqua : tokens.inkMuted,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _status,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: tokens.inkSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                if (_lastAsset != null) ...[
                  const SizedBox(height: 16),
                  IrisSurface(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        IrisSectionHeader(
                          title: 'Captured Preview',
                          trailing: IrisPill(
                            label: _lastAsset!.captureMethod,
                            tone: IrisTone.aqua,
                            size: IrisPillSize.compact,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: tokens.surfaceSunken,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 200),
                              child: _lastAsset!.originalBase64 != null
                                  ? Image.memory(
                                      base64Decode(_lastAsset!.originalBase64!),
                                      fit: BoxFit.contain,
                                      width: double.infinity,
                                    )
                                  : Image.file(
                                      File(_lastAsset!.originalPath),
                                      fit: BoxFit.contain,
                                      width: double.infinity,
                                    ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            );

            final rightEditorPane = _buildPackageEditor(context, tokens);

            if (twoPane) {
              return Padding(
                padding: const EdgeInsets.all(24),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 400,
                      child: SingleChildScrollView(child: leftControlsPane),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      child: SingleChildScrollView(child: rightEditorPane),
                    ),
                  ],
                ),
              );
            }

            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              children: [
                leftControlsPane,
                const SizedBox(height: 16),
                rightEditorPane,
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildPackageEditor(BuildContext context, LivingFlowTokens tokens) {
    final draft = _draft;
    return IrisSurface(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Structured Capture Package',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _ocrEngineUsed.isNotEmpty
                          ? 'Engine: $_ocrEngineUsed'
                          : 'OCR engine ready: ${DeviceLink.instance.activeOcrEngineLabel}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (_isDesktop)
                IrisButton(
                  label: 'Paste text',
                  icon: Icons.paste_rounded,
                  variant: IrisButtonVariant.ghost,
                  size: IrisButtonSize.sm,
                  onPressed: _busy ? null : _pasteTextManually,
                ),
              if (draft != null) ...[
                const SizedBox(width: 6),
                IrisPill(
                  label: 'OCR ${(draft.ocrConfidence * 100).round()}%',
                  tone: draft.ocrConfidence >= 0.72
                      ? IrisTone.success
                      : IrisTone.warning,
                  dot: true,
                ),
              ],
            ],
          ),

          if (draft != null && draft.reviewNotes.isNotEmpty) ...[
            const SizedBox(height: 12),
            IrisSurface(
              variant: IrisSurfaceVariant.sunken,
              borderColor: tokens.warning.withValues(alpha: 0.36),
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: draft.reviewNotes
                    .map(
                      (note) => Text(
                        '• $note',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.warning,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                    .toList(growable: false),
              ),
            ),
          ],

          const SizedBox(height: 14),
          TextField(
            controller: _questionController,
            minLines: 4,
            maxLines: 10,
            decoration: const InputDecoration(
              labelText: 'Extracted question text',
              hintText:
                  'Question stem appears here after box capture or clipboard paste…',
              alignLabelWithHint: true,
            ),
          ),

          if (draft != null && draft.options.isNotEmpty) ...[
            const SizedBox(height: 14),
            IrisSectionHeader(
              title: 'Detected MCQ Options (${draft.options.length})',
            ),
            const SizedBox(height: 8),
            ...draft.options.map(
              (opt) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: IrisSurface(
                  variant: IrisSurfaceVariant.sunken,
                  borderColor: opt.isVisibleAnswer
                      ? tokens.success.withValues(alpha: 0.42)
                      : null,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      IrisPill(
                        label: opt.label,
                        tone: opt.isVisibleAnswer
                            ? IrisTone.success
                            : IrisTone.accent,
                        size: IrisPillSize.compact,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          opt.text,
                          style: TextStyle(
                            color: tokens.inkPrimary,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                      if (opt.isVisibleAnswer)
                        Icon(
                          Icons.verified_rounded,
                          size: 16,
                          color: tokens.success,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],

          const SizedBox(height: 12),
          TextField(
            controller: _answerController,
            decoration: InputDecoration(
              labelText: 'Visible answer (only if shown in source)',
              hintText: 'Leave blank if no answer is visible on screen',
              helperText: draft?.visibleAnswer != null
                  ? 'Provenance: Visible in captured source'
                  : 'No visible answer detected — never guessed from options',
            ),
          ),

          const SizedBox(height: 14),
          IrisSegmentControl<String>(
            selected: _selectedTag,
            compact: true,
            items: _defaultTags
                .map((tag) => IrisSegmentItem(value: tag, label: tag))
                .toList(growable: false),
            onChanged: (tag) => setState(() => _selectedTag = tag),
          ),

          const SizedBox(height: 16),
          IrisButton(
            label: DeviceLink.instance.isLinked
                ? 'Save & Send to Mobile Companion'
                : 'Save & Queue for Mobile Sync',
            icon: Icons.send_rounded,
            size: IrisButtonSize.lg,
            expanded: true,
            onPressed: _busy ? null : _saveAndDispatch,
          ),
        ],
      ),
    );
  }
}
