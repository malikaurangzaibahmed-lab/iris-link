import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../models/collected_question.dart';
import '../../services/collection_store.dart';
import '../../services/companion_platform.dart';
import '../../services/device_link.dart';
import '../../ui/components/iris_ui.dart';
import '../../ui/theme/living_flow_theme.dart';

enum _CollectionFilter { all, needsReview, mcq, answered, pinned }

/// Windows Capture History & Android Collection Companion Inbox.
/// Master-detail inspector on desktop viewports; clean modal sheet editing on mobile.
class CollectionInboxScreen extends StatefulWidget {
  const CollectionInboxScreen({super.key});

  @override
  State<CollectionInboxScreen> createState() => _CollectionInboxScreenState();
}

class _CollectionInboxScreenState extends State<CollectionInboxScreen> {
  final _searchController = TextEditingController();
  _CollectionFilter _filter = _CollectionFilter.all;
  String? _selectedSessionId;
  String? _selectedQuestionId;
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<CollectedQuestion> _filterQuestions(List<CollectedQuestion> all) {
    return all.where((q) {
      if (_selectedSessionId != null && q.sessionId != _selectedSessionId) {
        return false;
      }
      if (_filter == _CollectionFilter.needsReview && !q.isUncertain) {
        return false;
      }
      if (_filter == _CollectionFilter.mcq && q.questionType != QuestionType.mcq) {
        return false;
      }
      if (_filter == _CollectionFilter.answered &&
          !q.hasVisibleOrCorrectedAnswer) {
        return false;
      }
      if (_filter == _CollectionFilter.pinned && !q.isPinned) {
        return false;
      }
      if (_query.isNotEmpty) {
        final needle = _query.toLowerCase();
        final inStem = q.effectiveQuestionText.toLowerCase().contains(needle);
        final inOptions =
            q.options.any((o) => o.text.toLowerCase().contains(needle));
        final inAnswer =
            (q.effectiveAnswer ?? '').toLowerCase().contains(needle);
        final inTags = q.tags.any((t) => t.toLowerCase().contains(needle));
        return inStem || inOptions || inAnswer || inTags;
      }
      return true;
    }).toList();
  }

  Future<void> _deleteWithUndo(
    BuildContext context,
    CollectedQuestion q,
  ) async {
    final removed = await CollectionStore.instance.removeQuestion(q.id);
    if (removed == null || !context.mounted) return;
    if (_selectedQuestionId == q.id) {
      setState(() => _selectedQuestionId = null);
    }
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Removed "${removed.displayHeadline}"'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => CollectionStore.instance.upsertQuestion(removed),
        ),
      ),
    );
  }

  void _openCorrectionSheet(BuildContext context, CollectedQuestion item) {
    final tokens = LivingFlowTokens.of(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom,
          ),
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
            decoration: BoxDecoration(
              color: tokens.acrylicElevated,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: tokens.acrylicBorder),
            ),
            child: SingleChildScrollView(
              child: _QuestionInspectorForm(
                key: ValueKey('sheet_${item.id}'),
                item: item,
                onSaved: () {
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
                onCancel: () => Navigator.of(ctx).pop(),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);

    return AnimatedBuilder(
      animation: CollectionStore.instance,
      builder: (context, _) {
        final store = CollectionStore.instance;
        final all = store.questions;
        final sessions = store.sessions;
        final filtered = _filterQuestions(all);

        CollectedQuestion? activeSelection;
        if (filtered.isNotEmpty) {
          activeSelection = filtered.firstWhere(
            (q) => q.id == _selectedQuestionId,
            orElse: () => filtered.first,
          );
        }

        return LayoutBuilder(
          builder: (context, constraints) {
            final masterDetail = constraints.maxWidth >= 960;

            final toolbar = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Captured Items',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          IrisPill(
                            label: '${all.length} total',
                            size: IrisPillSize.compact,
                            tone: IrisTone.neutral,
                          ),
                          if (store.uncertainCapturesCount > 0)
                            IrisPill(
                              label: '${store.uncertainCapturesCount} review',
                              size: IrisPillSize.compact,
                              tone: IrisTone.warning,
                              dot: true,
                            ),
                          if (store.pendingTransferCount > 0)
                            IrisPill(
                              label: '${store.pendingTransferCount} queued',
                              size: IrisPillSize.compact,
                              tone: IrisTone.accent,
                              dot: true,
                            ),
                        ],
                      ),
                    ),
                    if (all.isNotEmpty)
                      if (Theme.of(context).platform == TargetPlatform.windows ||
                          Theme.of(context).platform == TargetPlatform.linux ||
                          Theme.of(context).platform == TargetPlatform.macOS)
                        PopupMenuButton<String>(
                          tooltip: 'Export collection',
                          color: tokens.acrylicElevated,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(color: tokens.acrylicBorder),
                          ),
                          onSelected: (format) {
                            final payload = format == 'json'
                                ? store.exportAsJson(
                                    sessionId: _selectedSessionId,
                                  )
                                : store.exportAsMarkdown(
                                    sessionId: _selectedSessionId,
                                  );
                            Clipboard.setData(ClipboardData(text: payload));
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Exported ${format.toUpperCase()} to clipboard.',
                                ),
                              ),
                            );
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'markdown',
                              child: Text('Copy as Markdown'),
                            ),
                            PopupMenuItem(
                              value: 'json',
                              child: Text('Copy as structured JSON'),
                            ),
                          ],
                          child: Container(
                            height: 36,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: tokens.surfaceSunken,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: tokens.acrylicBorder),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.ios_share_rounded,
                                  size: 15,
                                  color: tokens.primaryAccent,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'Export',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: tokens.inkPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        GlassPullDownButton(
                          label: 'Export',
                        icon: Icon(
                          Icons.ios_share_rounded,
                          size: 15,
                          color: tokens.primaryAccent,
                        ),
                        buttonHeight: 36,
                        menuWidth: 230,
                        quality: GlassQuality.premium,
                        onSelected: (format) async {
                          if (format == 'Share to Apps...') {
                            final payload = store.exportAsMarkdown(
                              sessionId: _selectedSessionId,
                            );
                            final shared = await CompanionPlatform.shareCapture(
                              text: payload,
                              subject: 'IRIS Link Collection',
                            );
                            if (!shared && context.mounted) {
                              Clipboard.setData(
                                ClipboardData(text: payload),
                              );
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Copied Markdown collection for sharing.',
                                  ),
                                ),
                              );
                            }
                            return;
                          }
                          final payload = format == 'Copy as structured JSON'
                              ? store.exportAsJson(
                                  sessionId: _selectedSessionId,
                                )
                              : store.exportAsMarkdown(
                                  sessionId: _selectedSessionId,
                                );
                          Clipboard.setData(ClipboardData(text: payload));
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                format == 'Copy as structured JSON'
                                    ? 'Exported JSON to clipboard.'
                                    : 'Exported MARKDOWN to clipboard.',
                              ),
                            ),
                          );
                        },
                        items: [
                          GlassMenuItem(
                            title: 'Share to Apps...',
                            icon: Icon(
                              Icons.share_rounded,
                              size: 18,
                              color: tokens.primaryAccent,
                            ),
                            onTap: () {},
                          ),
                          GlassMenuItem(
                            title: 'Copy as Markdown',
                            icon: Icon(
                              Icons.description_outlined,
                              size: 18,
                              color: tokens.secondaryAqua,
                            ),
                            onTap: () {},
                          ),
                          GlassMenuItem(
                            title: 'Copy as structured JSON',
                            icon: Icon(
                              Icons.data_object_rounded,
                              size: 18,
                              color: tokens.primaryAccent,
                            ),
                            onTap: () {},
                          ),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _searchController,
                  onChanged: (v) => setState(() => _query = v.trim()),
                  decoration: InputDecoration(
                    hintText: 'Search questions, MCQ options, answers, tags…',
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                            icon: const Icon(Icons.close_rounded, size: 16),
                          )
                        : null,
                  ),
                ),
                const SizedBox(height: 10),
                IrisSegmentControl<_CollectionFilter>(
                  selected: _filter,
                  compact: true,
                  items: [
                    IrisSegmentItem(
                      value: _CollectionFilter.all,
                      label: 'All',
                      count: all.length,
                    ),
                    IrisSegmentItem(
                      value: _CollectionFilter.needsReview,
                      label: 'Review',
                      count: store.uncertainCapturesCount,
                    ),
                    const IrisSegmentItem(
                      value: _CollectionFilter.mcq,
                      label: 'MCQs',
                    ),
                    const IrisSegmentItem(
                      value: _CollectionFilter.answered,
                      label: 'Answered',
                    ),
                    const IrisSegmentItem(
                      value: _CollectionFilter.pinned,
                      label: 'Pinned',
                    ),
                  ],
                  onChanged: (f) => setState(() => _filter = f),
                ),
                if (sessions.length > 1) ...[
                  const SizedBox(height: 8),
                  IrisSegmentControl<String>(
                    selected: _selectedSessionId ?? '__all__',
                    compact: true,
                    items: [
                      const IrisSegmentItem(
                        value: '__all__',
                        label: 'All sessions',
                      ),
                      ...sessions.map(
                        (s) => IrisSegmentItem(
                          value: s.id,
                          label: s.title,
                        ),
                      ),
                    ],
                    onChanged: (id) => setState(
                      () => _selectedSessionId = id == '__all__' ? null : id,
                    ),
                  ),
                ],
              ],
            );

            final emptyState = Center(
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(vertical: 52, horizontal: 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: tokens.surfaceSunken,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: tokens.acrylicBorder),
                      ),
                      child: Icon(
                        Icons.inbox_outlined,
                        size: 26,
                        color: tokens.inkMuted,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      all.isEmpty
                          ? 'No captures collected yet'
                          : 'No matching captures',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      all.isEmpty
                          ? 'Hold Ctrl + wiggle your cursor anywhere or select a region in Collect.'
                          : 'Try clearing your search query or switching filter pills.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            );

            if (masterDetail) {
              return Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    toolbar,
                    const SizedBox(height: 16),
                    Expanded(
                      child: filtered.isEmpty
                          ? IrisSurface(child: emptyState)
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  flex: 5,
                                  child: ListView.separated(
                                    itemCount: filtered.length,
                                    separatorBuilder: (_, __) =>
                                        const SizedBox(height: 12),
                                    itemBuilder: (context, index) {
                                      final item = filtered[index];
                                      final selected =
                                          activeSelection?.id == item.id;
                                      return _QuestionCard(
                                        item: item,
                                        selected: selected,
                                        compactPreview: true,
                                        onOpen: () => setState(
                                            () => _selectedQuestionId = item.id),
                                        onDelete: () =>
                                            _deleteWithUndo(context, item),
                                      );
                                    },
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  flex: 6,
                                  child: activeSelection == null
                                      ? const SizedBox.shrink()
                                      : IrisSurface(
                                          padding: const EdgeInsets.all(20),
                                          child: SingleChildScrollView(
                                            child: _QuestionInspectorForm(
                                              key: ValueKey(
                                                  'pane_${activeSelection.id}'),
                                              item: activeSelection,
                                            ),
                                          ),
                                        ),
                                ),
                              ],
                            ),
                    ),
                  ],
                ),
              );
            }

            return CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.all(16),
                  sliver: SliverToBoxAdapter(child: toolbar),
                ),
                if (filtered.isEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 104),
                    sliver: SliverToBoxAdapter(
                      child: IrisSurface(child: emptyState),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 104),
                    sliver: SliverList.builder(
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final item = filtered[index];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Dismissible(
                            key: ValueKey(item.id),
                            direction: DismissDirection.endToStart,
                            onDismissed: (_) => _deleteWithUndo(context, item),
                            background: Container(
                              alignment: Alignment.centerRight,
                              padding: const EdgeInsets.only(right: 20),
                              decoration: BoxDecoration(
                                color: tokens.danger.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(
                                  LivingFlowTokens.radiusMd,
                                ),
                              ),
                              child: Icon(
                                Icons.delete_outline_rounded,
                                color: tokens.danger,
                              ),
                            ),
                            child: _QuestionCard(
                              item: item,
                              onOpen: () =>
                                  _openCorrectionSheet(context, item),
                              onDelete: () => _deleteWithUndo(context, item),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

class _QuestionInspectorForm extends StatefulWidget {
  const _QuestionInspectorForm({
    super.key,
    required this.item,
    this.onSaved,
    this.onCancel,
  });

  final CollectedQuestion item;
  final VoidCallback? onSaved;
  final VoidCallback? onCancel;

  @override
  State<_QuestionInspectorForm> createState() => _QuestionInspectorFormState();
}

class _QuestionInspectorFormState extends State<_QuestionInspectorForm> {
  late final TextEditingController _questionCtrl;
  late final TextEditingController _answerCtrl;
  late final TextEditingController _tagsCtrl;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _questionCtrl =
        TextEditingController(text: widget.item.effectiveQuestionText);
    _answerCtrl =
        TextEditingController(text: widget.item.effectiveAnswer ?? '');
    _tagsCtrl = TextEditingController(text: widget.item.tags.join(', '));
  }

  @override
  void dispose() {
    _questionCtrl.dispose();
    _answerCtrl.dispose();
    _tagsCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveCorrection() async {
    setState(() => _saving = true);
    final item = widget.item;
    final newQ = _questionCtrl.text.trim();
    final newA = _answerCtrl.text.trim();
    final parsedTags = _tagsCtrl.text
        .split(',')
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();

    final AnswerProvenance nextProv;
    if (newA.isEmpty) {
      nextProv = AnswerProvenance.none;
    } else if (item.visibleAnswer != null &&
        newA == item.visibleAnswer!.trim() &&
        item.answerProvenance == AnswerProvenance.sourceVisible) {
      nextProv = AnswerProvenance.sourceVisible;
    } else {
      nextProv = AnswerProvenance.userCorrected;
    }

    final updated = item.copyWith(
      userCorrectedQuestion: newQ != item.questionText ? newQ : null,
      userCorrectedAnswer:
          nextProv == AnswerProvenance.userCorrected ? newA : null,
      answerProvenance: nextProv,
      processingStatus: ProcessingStatus.complete,
      tags: parsedTags,
    );

    await CollectionStore.instance.upsertQuestion(updated);
    await DeviceLink.instance.dispatchQuestion(updated, isUpdate: true);
    if (mounted) {
      setState(() => _saving = false);
      widget.onSaved?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Correction saved & synced.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final tokens = LivingFlowTokens.of(context);
    final confPct = (item.ocrConfidence * 100).round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Capture Inspector',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      IrisPill(
                        label: item.ocrEngine,
                        tone: IrisTone.neutral,
                        size: IrisPillSize.compact,
                      ),
                      IrisPill(
                        label: 'OCR $confPct%',
                        tone: confPct >= 72
                            ? IrisTone.success
                            : IrisTone.warning,
                        size: IrisPillSize.compact,
                      ),
                      IrisPill(
                        label: item.captureMethod,
                        tone: IrisTone.aqua,
                        size: IrisPillSize.compact,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (Theme.of(context).platform != TargetPlatform.windows &&
                    Theme.of(context).platform != TargetPlatform.linux &&
                    Theme.of(context).platform != TargetPlatform.macOS)
                  IrisButton(
                    label: 'Type on PC',
                    icon: Icons.keyboard_alt_outlined,
                    variant: IrisButtonVariant.primary,
                    size: IrisButtonSize.sm,
                    onPressed: () {
                      final text = _answerCtrl.text.trim().isNotEmpty
                          ? _answerCtrl.text.trim()
                          : _formatCaptureShareText(
                              item,
                              questionOverride: _questionCtrl.text,
                              answerOverride: _answerCtrl.text,
                            );
                      if (!DeviceLink.instance.isLinked) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Connect to your Desktop PC in Pair tab first.',
                            ),
                          ),
                        );
                        return;
                      }
                      DeviceLink.instance.sendRemoteAutoType(
                        text: text,
                        typingMode: 'wiggle',
                      );
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Armed on PC — place cursor in box and wiggle mouse to type.',
                          ),
                        ),
                      );
                    },
                  ),
                IrisButton(
                  label: 'Share',
                  icon: Icons.share_rounded,
                  variant: IrisButtonVariant.aqua,
                  size: IrisButtonSize.sm,
                  onPressed: () => _shareCaptureItem(
                    context,
                    item,
                    questionOverride: _questionCtrl.text,
                    answerOverride: _answerCtrl.text,
                  ),
                ),
                IrisButton(
                  label: 'Copy Q&A',
                  icon: Icons.copy_rounded,
                  variant: IrisButtonVariant.secondary,
                  size: IrisButtonSize.sm,
                  onPressed: () {
                    final text = _formatCaptureShareText(
                      item,
                      questionOverride: _questionCtrl.text,
                      answerOverride: _answerCtrl.text,
                    );
                    Clipboard.setData(ClipboardData(text: text));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Copied Q&A to clipboard.')),
                    );
                  },
                ),
              ],
            ),
          ],
        ),

        if (_hasImage(item)) ...[
          const SizedBox(height: 14),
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
                constraints: const BoxConstraints(maxHeight: 220),
                child: _buildImageWidget(item),
              ),
            ),
          ),
        ],

        if (item.reviewNotes.isNotEmpty) ...[
          const SizedBox(height: 12),
          IrisSurface(
            variant: IrisSurfaceVariant.sunken,
            borderColor: tokens.warning.withValues(alpha: 0.36),
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: item.reviewNotes
                  .map(
                    (n) => Text(
                      '• $n',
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

        const SizedBox(height: 16),
        TextField(
          controller: _questionCtrl,
          minLines: 3,
          maxLines: 8,
          decoration: const InputDecoration(
            labelText: 'Question text',
            alignLabelWithHint: true,
          ),
        ),

        if (item.options.isNotEmpty) ...[
          const SizedBox(height: 14),
          IrisSectionHeader(title: 'Options (${item.options.length})'),
          const SizedBox(height: 8),
          ...item.options.map(
            (opt) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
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
                        fontSize: 13.5,
                        height: 1.4,
                        color: tokens.inkPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],

        const SizedBox(height: 12),
        TextField(
          controller: _answerCtrl,
          decoration: InputDecoration(
            labelText: 'Answer (${item.provenanceLabel})',
            hintText: 'Leave blank if answer is not confirmed',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _tagsCtrl,
          decoration: const InputDecoration(
            labelText: 'Tags (comma-separated)',
            hintText: 'Quiz, Chapter 3, Midterm',
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            if (widget.onCancel != null) ...[
              Expanded(
                child: IrisButton(
                  label: 'Cancel',
                  variant: IrisButtonVariant.secondary,
                  expanded: true,
                  onPressed: widget.onCancel,
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: IrisButton(
                label: _saving ? 'Saving…' : 'Save & Sync Correction',
                icon: Icons.check_rounded,
                loading: _saving,
                expanded: true,
                onPressed: _saving ? null : _saveCorrection,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

final Map<String, bool> _fileExistsCache = {};
final Map<String, Uint8List> _decodedImageCache = {};

bool _cachedFileExists(String path) {
  final hit = _fileExistsCache[path];
  if (hit != null) return hit;
  final exists = File(path).existsSync();
  if (_fileExistsCache.length >= 128) {
    _fileExistsCache.remove(_fileExistsCache.keys.first);
  }
  _fileExistsCache[path] = exists;
  return exists;
}

Uint8List _cachedBase64Bytes(String key, String rawBase64) {
  final hit = _decodedImageCache[key];
  if (hit != null) return hit;
  final bytes = base64Decode(rawBase64);
  if (_decodedImageCache.length >= 24) {
    _decodedImageCache.remove(_decodedImageCache.keys.first);
  }
  _decodedImageCache[key] = bytes;
  return bytes;
}

bool _hasImage(CollectedQuestion item) {
  if (item.originalImagePath != null &&
      _cachedFileExists(item.originalImagePath!)) {
    return true;
  }
  if (item.originalImageBase64 != null &&
      item.originalImageBase64!.isNotEmpty) {
    return true;
  }
  return false;
}

Widget _buildImageWidget(CollectedQuestion item) {
  if (item.originalImagePath != null &&
      _cachedFileExists(item.originalImagePath!)) {
    return Image.file(
      File(item.originalImagePath!),
      fit: BoxFit.contain,
      width: double.infinity,
      cacheWidth: 960,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
    );
  }
  final b64 = item.originalImageBase64!;
  final bytes = _cachedBase64Bytes('${item.id}_${b64.length}', b64);
  return Image.memory(
    bytes,
    fit: BoxFit.contain,
    width: double.infinity,
    cacheWidth: 960,
    gaplessPlayback: true,
    filterQuality: FilterQuality.medium,
  );
}

String _formatCaptureShareText(
  CollectedQuestion item, {
  String? questionOverride,
  String? answerOverride,
}) {
  final qText = (questionOverride ?? item.effectiveQuestionText).trim();
  final buf = StringBuffer(qText);
  for (final opt in item.options) {
    buf.write('\n${opt.label}. ${opt.text}');
  }
  final ans = (answerOverride ?? item.effectiveAnswer ?? '').trim();
  if (ans.isNotEmpty) {
    buf.write('\nAnswer: $ans');
  }
  return buf.toString();
}

Future<void> _shareCaptureItem(
  BuildContext context,
  CollectedQuestion item, {
  String? questionOverride,
  String? answerOverride,
}) async {
  final text = _formatCaptureShareText(
    item,
    questionOverride: questionOverride,
    answerOverride: answerOverride,
  );
  final opened = await CompanionPlatform.shareCapture(
    text: text,
    subject: 'IRIS Link · ${item.typeLabel}',
    imagePath: item.originalImagePath,
    imageBase64: item.originalImageBase64,
  );
  if (!opened && context.mounted) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Copied capture to clipboard for sharing.')),
    );
  }
}

class _QuestionCard extends StatelessWidget {
  const _QuestionCard({
    required this.item,
    required this.onOpen,
    required this.onDelete,
    this.selected = false,
    this.compactPreview = false,
  });

  final CollectedQuestion item;
  final VoidCallback onOpen;
  final VoidCallback onDelete;
  final bool selected;
  final bool compactPreview;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final confPct = (item.ocrConfidence * 100).round();

    return IrisSurface(
      onTap: onOpen,
      backgroundColor:
          selected ? tokens.surfaceActive : tokens.acrylicSurface,
      borderColor: selected
          ? tokens.primaryAccent
          : item.isUncertain
              ? tokens.warning.withValues(alpha: 0.36)
              : null,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    IrisPill(
                      label: item.typeLabel,
                      tone: IrisTone.neutral,
                      size: IrisPillSize.compact,
                    ),
                    Text(
                      'OCR $confPct%',
                      style: tokens.monoStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color:
                            confPct >= 72 ? tokens.inkMuted : tokens.warning,
                      ),
                    ),
                    if (item.isUncertain)
                      const IrisPill(
                        label: 'Review',
                        tone: IrisTone.warning,
                        size: IrisPillSize.compact,
                      ),
                  ],
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Share',
                onPressed: () => _shareCaptureItem(context, item),
                icon: Icon(
                  Icons.share_outlined,
                  size: 17,
                  color: tokens.secondaryAqua,
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: item.isPinned ? 'Unpin' : 'Pin',
                onPressed: () => CollectionStore.instance.togglePin(item.id),
                icon: Icon(
                  item.isPinned
                      ? Icons.push_pin_rounded
                      : Icons.push_pin_outlined,
                  size: 17,
                  color: item.isPinned ? tokens.primaryAccent : tokens.inkMuted,
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Delete',
                onPressed: onDelete,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 17,
                  color: tokens.inkMuted,
                ),
              ),
            ],
          ),
          if (!compactPreview && _hasImage(item)) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 112),
                child: _buildImageWidget(item),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Text(
            item.effectiveQuestionText,
            maxLines: compactPreview ? 3 : 6,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
              height: 1.45,
              color: tokens.inkPrimary,
            ),
          ),
          if (!compactPreview && item.options.isNotEmpty) ...[
            const SizedBox(height: 10),
            ...item.options.map(
              (opt) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${opt.label}. ',
                      style: tokens.monoStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: opt.isVisibleAnswer
                            ? tokens.success
                            : tokens.primaryAccent,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        opt.text,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: tokens.inkSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (item.hasVisibleOrCorrectedAnswer) ...[
            const SizedBox(height: 10),
            IrisPill(
              label: '${item.provenanceLabel}: ${item.effectiveAnswer}',
              tone: IrisTone.success,
              size: IrisPillSize.compact,
              icon: Icons.verified_outlined,
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Text(
                item.capturedAt.toLocal().toString().substring(0, 16),
                style: tokens.monoStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: tokens.inkMuted,
                ),
              ),
              const Spacer(),
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: item.transferStatus == TransferStatus.transferred
                      ? tokens.success
                      : item.transferStatus == TransferStatus.queued
                          ? tokens.warning
                          : tokens.inkMuted,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                item.transferStatus == TransferStatus.transferred
                    ? 'Synced'
                    : item.transferStatus == TransferStatus.queued
                        ? 'Queued'
                        : 'Local',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: item.transferStatus == TransferStatus.transferred
                      ? tokens.success
                      : item.transferStatus == TransferStatus.queued
                          ? tokens.warning
                          : tokens.inkMuted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
