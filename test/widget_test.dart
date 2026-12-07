import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_link/app.dart';
import 'package:iris_link/models/collected_question.dart';
import 'package:iris_link/models/collection_session.dart';
import 'package:iris_link/services/app_settings.dart';
import 'package:iris_link/services/collection_store.dart';
import 'package:iris_link/services/lan_client.dart';
import 'package:iris_link/services/lan_host.dart';
import 'package:iris_link/services/layout_ocr_service.dart';
import 'package:iris_link/services/question_extractor.dart';
import 'package:iris_link/services/sync_protocol.dart';
import 'package:iris_link/services/wake_gesture_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('renders IRIS Link dashboard with session overview',
      (tester) async {
    await tester.pumpWidget(const IrisLinkApp());
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('IRIS LINK'), findsOneWidget);
    expect(find.text('Session'), findsAtLeastNWidgets(1));
    expect(find.text('Settings'), findsAtLeastNWidgets(1));
  });

  testWidgets('renders mobile companion views cleanly at 412x915',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const IrisLinkApp());
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('IRIS LINK'), findsOneWidget);
    await tester.tap(find.text('Inbox').first);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Captured Items'), findsOneWidget);

    await tester.tap(find.text('Settings').first);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Appearance & Interface'), findsOneWidget);
  });

  testWidgets('renders full Windows desktop studio shell without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(1320, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const IrisLinkApp());
    await tester.pump(const Duration(milliseconds: 150));

    expect(find.text('IRIS LINK'), findsOneWidget);
    expect(find.text('Collect'), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Mobile Link'), findsOneWidget);

    await tester.tap(find.text('Collect'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Structured Capture Package'), findsOneWidget);

    await tester.tap(find.text('Mobile Link'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Mobile Link & Sync'), findsOneWidget);

    await tester.tap(find.text('History'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Captured Items'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Require Ctrl + wiggle/swipe'), findsOneWidget);
    expect(find.text('Stealth Guest AI Popup'), findsOneWidget);
    expect(find.text('No-login AI popup on capture'), findsOneWidget);
    expect(find.text('Keep signed in across prompts'), findsOneWidget);
    expect(find.text('Answer only'), findsWidgets);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('renders compact Windows rail at 800x600 without overflow',
      (tester) async {
    await tester.pumpWidget(const IrisLinkApp());
    await tester.pump(const Duration(milliseconds: 150));

    expect(find.text('IRIS LINK'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pump(const Duration(milliseconds: 150));
    final aiHeader = find.text('Stealth Guest AI Popup');
    await tester.scrollUntilVisible(
      aiHeader,
      160,
      scrollable: find.byType(Scrollable).last,
    );
    expect(aiHeader, findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  test('LayoutOcrService.parseTesseractTsv computes confidence and lines', () {
    const sampleTsv =
        'level\tpage_num\tblock_num\tpar_num\tline_num\tword_num\tleft\ttop\twidth\theight\tconf\ttext\n'
        '5\t1\t1\t1\t1\t1\t10\t10\t50\t20\t95\tWhat\n'
        '5\t1\t1\t1\t1\t2\t65\t10\t20\t20\t90\tis\n'
        '5\t1\t1\t1\t1\t3\t90\t10\t40\t20\t45\tTCP?\n'
        '5\t1\t1\t2\t1\t1\t10\t40\t20\t20\t92\tA.\n'
        '5\t1\t1\t2\t1\t2\t35\t40\t80\t20\t88\tProtocol\n';

    final parsed = LayoutOcrService.parseTesseractTsv(sampleTsv);
    expect(parsed.lines.length, 2);
    expect(parsed.lines.first.text, 'What is TCP?');
    expect(parsed.lowConfidenceWords, contains('TCP?'));
    expect(parsed.averageConfidence, closeTo(0.82, 0.01));
  });

  test('QuestionExtractor does NOT assume an answer when only options exist',
      () {
    const ocr = LayoutOcrResult(
      fullText: 'Q1. Which data structure uses FIFO?\n'
          'A. Stack\n'
          'B. Queue\n'
          'C. Tree\n'
          'D. Graph',
      lines: [],
      averageConfidence: 0.94,
      lowConfidenceWords: [],
      engine: 'Tesseract TSV',
    );

    final draft = QuestionExtractor.extract(ocr);
    expect(draft.questionType, QuestionType.mcq);
    expect(draft.options.length, 4);
    expect(draft.visibleAnswer, isNull);
    expect(draft.answerProvenance, AnswerProvenance.none);
    expect(draft.options.every((o) => !o.isVisibleAnswer), isTrue);
    expect(draft.processingStatus, ProcessingStatus.complete);
  });

  test(
      'QuestionExtractor detects explicit visible answer with sourceVisible provenance',
      () {
    const ocr = LayoutOcrResult(
      fullText: '2. Which protocol is connection-oriented?\n'
          'A. UDP\n'
          'B. TCP\n'
          'Correct Answer: B',
      lines: [],
      averageConfidence: 0.91,
      lowConfidenceWords: [],
      engine: 'Tesseract TSV',
    );

    final draft = QuestionExtractor.extract(ocr);
    expect(draft.questionType, QuestionType.mcq);
    expect(draft.visibleAnswer, 'B');
    expect(draft.answerProvenance, AnswerProvenance.sourceVisible);
    expect(draft.options[1].isVisibleAnswer, isTrue);
  });

  test('QuestionExtractor flags low-confidence OCR as needsReview', () {
    const ocr = LayoutOcrResult(
      fullText: 'What is entropy?\nA. Disorder\nB. Energy',
      lines: [],
      averageConfidence: 0.54,
      lowConfidenceWords: ['entropy?'],
      engine: 'Tesseract TSV',
    );

    final draft = QuestionExtractor.extract(ocr);
    expect(draft.processingStatus, ProcessingStatus.needsReview);
    expect(draft.reviewNotes, isNotEmpty);
  });

  test(
      'CollectionSession and CollectedQuestion round-trip through SyncEnvelope',
      () {
    final session = CollectionSession.start(
      title: 'Networking Quiz 2',
      hostDeviceName: 'DESKTOP-LAB',
    );
    final q = CollectedQuestion.create(
      sessionId: session.id,
      questionText: 'What port does HTTPS use?',
      rawOcrText: 'What port does HTTPS use?\nA. 80\nB. 443',
      questionType: QuestionType.mcq,
      options: const [
        QuestionOption(label: 'A', text: '80'),
        QuestionOption(label: 'B', text: '443'),
      ],
      answerProvenance: AnswerProvenance.none,
      ocrConfidence: 0.93,
      processingStatus: ProcessingStatus.complete,
    );

    final env = SyncEnvelope(
      type: SyncMessageType.questionCreated,
      sentAt: DateTime.now().toUtc(),
      session: session,
      question: q,
    );
    final decoded = SyncEnvelope.fromJson(env.toJson());
    expect(decoded.session?.title, 'Networking Quiz 2');
    expect(decoded.question?.id, q.id);
    expect(decoded.question?.options.length, 2);
    expect(decoded.question?.answerProvenance, AnswerProvenance.none);
  });

  test('CursorWiggleDetector triggers on rapid back-and-forth reversals', () {
    final detector = CursorWiggleDetector(
      requiredReversals: 4,
      minSegmentDistance: 20,
      window: const Duration(milliseconds: 900),
      cooldown: const Duration(milliseconds: 1500),
    );
    final t0 = DateTime(2026, 12, 1, 10, 0, 0);
    final points = <Offset>[
      const Offset(100, 100),
      const Offset(140, 100),
      const Offset(105, 100),
      const Offset(145, 100),
      const Offset(105, 100),
      const Offset(145, 100),
    ];
    var triggered = false;
    for (var i = 0; i < points.length; i++) {
      if (detector.addSample(
          points[i], t0.add(Duration(milliseconds: i * 80)))) {
        triggered = true;
      }
    }
    expect(triggered, isTrue);
    expect(
      detector.addSample(
          const Offset(100, 100), t0.add(const Duration(milliseconds: 520))),
      isFalse,
    );
  });

  test('CursorWiggleDetector supports diagonal shakes with peak tracking', () {
    final detector = CursorWiggleDetector(
      requiredReversals: 4,
      minSegmentDistance: 16,
    );
    final t0 = DateTime(2026, 12, 1, 10, 0, 0);
    // Simulate high-rate diagonal shake with turning peaks
    final points = <Offset>[
      const Offset(200, 200),
      const Offset(215, 212),
      const Offset(232, 224),
      const Offset(240, 230), // peak 1
      const Offset(220, 215), // reversal 1
      const Offset(205, 202), // peak 2
      const Offset(228, 220), // reversal 2
      const Offset(242, 232), // peak 3
      const Offset(216, 210), // reversal 3
      const Offset(198, 195), // peak 4
      const Offset(224, 216), // reversal 4
    ];
    var triggered = false;
    for (var i = 0; i < points.length; i++) {
      if (detector.addSample(
          points[i], t0.add(Duration(milliseconds: i * 30)))) {
        triggered = true;
      }
    }
    expect(triggered, isTrue);
  });

  test('CursorWiggleDetector ignores smooth linear and curved cursor movement',
      () {
    final detector = CursorWiggleDetector();
    final t0 = DateTime(2026, 12, 1, 10, 0, 0);
    var triggered = false;
    for (var i = 0; i < 12; i++) {
      if (detector.addSample(
        Offset(100.0 + i * 25.0, 200.0 + i * i * 1.5),
        t0.add(Duration(milliseconds: i * 45)),
      )) {
        triggered = true;
      }
    }
    expect(triggered, isFalse);
  });

  test('AppSettings defaults Spotlight Sweep and Guest AI popup settings', () {
    expect(AppSettings.instance.spotlightSweepSeconds, 0);
    expect(AppSettings.instance.aiPopupPrompt, 'Answer only');
    expect(AppSettings.instance.aiPopupAutoSubmit, isTrue);
    expect(AppSettings.instance.aiPopupExcludeFromCapture, isTrue);
    expect(AppSettings.instance.aiPopupPersistSession, isTrue);
  });

  testWidgets('opens interactive Setup & Guide flow from mobile Settings',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const IrisLinkApp());
    await tester.pump(const Duration(milliseconds: 120));

    await tester.tap(find.text('Settings').first);
    await tester.pump(const Duration(milliseconds: 120));

    final guideFinder = find.text('Open Setup & Interactive Guide');
    final settingsScrollable = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .last;
    await tester.scrollUntilVisible(
      guideFinder,
      120,
      scrollable: settingsScrollable,
    );
    await tester.tap(guideFinder);
    await tester.pumpAndSettle();

    expect(find.text('IRIS Link Setup & Guide'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('Continue'));
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(find.text('Get Started'), findsOneWidget);
    await tester.tap(find.text('Get Started'));
    await tester.pumpAndSettle();
    expect(find.text('IRIS Link Setup & Guide'), findsNothing);
  });

  testWidgets('opens interactive Setup & Guide flow on Windows desktop',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1320, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const IrisLinkApp());
    await tester.pump(const Duration(milliseconds: 150));

    await tester.tap(find.text('Settings'));
    await tester.pump(const Duration(milliseconds: 150));

    final guideFinder = find.text('Open Setup & Interactive Guide');
    expect(guideFinder, findsOneWidget);
    await tester.tap(guideFinder);
    await tester.pumpAndSettle();

    expect(find.text('IRIS Link Setup & Guide'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('Global Cursor Trigger'), findsOneWidget);
    await tester.tap(find.byTooltip('Close Guide'));
    await tester.pumpAndSettle();
    expect(find.text('IRIS Link Setup & Guide'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('received capture exposes Share action on mobile Inbox',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.runAsync(() async {
      final session = CollectionSession.start(
        title: 'Biology Review',
        hostDeviceName: 'WIN-STUDIO',
      );
      await CollectionStore.instance.upsertSession(session);
      await CollectionStore.instance.upsertQuestion(
        CollectedQuestion.create(
          sessionId: session.id,
          questionText: 'What organelle produces ATP?',
          rawOcrText:
              'What organelle produces ATP?\nA. Ribosome\nB. Mitochondria',
          questionType: QuestionType.mcq,
          options: const [
            QuestionOption(label: 'A', text: 'Ribosome'),
            QuestionOption(label: 'B', text: 'Mitochondria'),
          ],
          visibleAnswer: 'B',
          answerProvenance: AnswerProvenance.sourceVisible,
          ocrConfidence: 0.96,
          processingStatus: ProcessingStatus.complete,
        ),
      );
    });

    await tester.pumpWidget(const IrisLinkApp());
    await tester.pump(const Duration(milliseconds: 120));

    await tester.tap(find.text('Inbox').first);
    await tester.pump(const Duration(milliseconds: 150));

    final shareIcon = find.byTooltip('Share');
    expect(shareIcon, findsWidgets);
    await tester.tap(shareIcon.first);
    await tester.pump(const Duration(milliseconds: 200));

    expect(
      find.text('Copied capture to clipboard for sharing.'),
      findsOneWidget,
    );
  });

  test('SyncEnvelope round-trips remoteTypeRequest and remoteTypeStatus', () {
    final req = SyncEnvelope(
      type: SyncMessageType.remoteTypeRequest,
      sentAt: DateTime.now().toUtc(),
      text: 'Mitochondria\nline 2',
      typingMode: 'wiggle',
      charDelayMs: 46,
    );
    final decReq = SyncEnvelope.fromJson(req.toJson());
    expect(decReq.type, SyncMessageType.remoteTypeRequest);
    expect(decReq.text, 'Mitochondria\nline 2');
    expect(decReq.typingMode, 'wiggle');
    expect(decReq.charDelayMs, 46);

    final st = SyncEnvelope(
      type: SyncMessageType.remoteTypeStatus,
      sentAt: DateTime.now().toUtc(),
      typingMode: 'done',
      message: 'Typed 19 chars letter-by-letter',
    );
    final decSt = SyncEnvelope.fromJson(st.toJson());
    expect(decSt.type, SyncMessageType.remoteTypeStatus);
    expect(decSt.typingMode, 'done');
    expect(decSt.message, 'Typed 19 chars letter-by-letter');
  });

  testWidgets('mobile Session tab displays Remote Keyboard Auto-Type card cleanly',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const IrisLinkApp());
    await tester.pump(const Duration(milliseconds: 120));

    final cardTitle = find.text('Remote Keyboard · Type on PC');
    await tester.scrollUntilVisible(
      cardTitle,
      140,
      scrollable: find.byType(Scrollable).first,
    );
    expect(cardTitle, findsOneWidget);
    expect(find.text('Paste'), findsOneWidget);
    expect(find.text('Wiggle Type'), findsOneWidget);
    expect(find.text('Type Now'), findsOneWidget);
  });

  test('LanHost tracks multiple devices with identical names by deviceId',
      () async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.instance.load();
    await CollectionStore.instance.load();

    final host = LanHost();
    await host.start(silent: true);
    expect(host.isRunning, isTrue);
    expect(host.pairingPayload['hosts'], isA<List<String>>());

    final url = 'ws://127.0.0.1:${host.port}/sync?token=${host.token}';
    final ws1 = await WebSocket.connect(url);
    final ws2 = await WebSocket.connect(url);

    ws1.add(jsonEncode(SyncEnvelope(
      type: SyncMessageType.hello,
      sentAt: DateTime.now().toUtc(),
      deviceId: 'dev-uuid-1',
      deviceName: 'Android Companion',
      deviceRole: 'android-companion',
    ).toJson()));
    ws2.add(jsonEncode(SyncEnvelope(
      type: SyncMessageType.hello,
      sentAt: DateTime.now().toUtc(),
      deviceId: 'dev-uuid-2',
      deviceName: 'Android Companion',
      deviceRole: 'android-companion',
    ).toJson()));

    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(host.connectedClients, 2);
    expect(host.peers.map((p) => p.id).toSet(), {'dev-uuid-1', 'dev-uuid-2'});

    await host.disconnectPeer('dev-uuid-1');
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(host.connectedClients, 1);
    expect(host.peers.single.id, 'dev-uuid-2');

    await ws1.close();
    await ws2.close();
    await host.stop();
  });

  test('LanClient races candidate hosts and falls back to reachable IP',
      () async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.instance.load();
    await CollectionStore.instance.load();

    final host = LanHost();
    await host.start(silent: true);
    final client = LanClient();

    await client.connect(
      host: '192.0.2.254', // unreachable TEST-NET-1
      alternateHosts: const ['127.0.0.1'],
      port: host.port,
      token: host.token!,
      hostDeviceName: 'Test Host',
      hostId: AppSettings.instance.hostId,
    );

    expect(client.isConnected, isTrue);
    expect(client.connectedEndpoint, '127.0.0.1:${host.port}');

    await client.disconnect(forgetPairing: true);
    await host.stop();
  });

  testWidgets('mobile Pair tab renders responsive pairing controls at 360x740',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const IrisLinkApp());
    await tester.pump(const Duration(milliseconds: 120));

    await tester.tap(find.text('Pair').first);
    await tester.pump(const Duration(milliseconds: 150));

    expect(find.text('Nearby PCs (0)'), findsOneWidget);
    expect(find.text('Scan Wi-Fi'), findsOneWidget);
    expect(find.text('Scan QR'), findsOneWidget);
    expect(find.text('Paste code'), findsOneWidget);
  });

  testWidgets(
      'renders full Linux desktop studio shell without LiquidGlass shader errors',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1240, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const IrisLinkApp());
    await tester.pump(const Duration(milliseconds: 150));

    expect(find.text('IRIS LINK'), findsOneWidget);
    expect(find.text('Linux Studio'), findsOneWidget);
    expect(find.text('Linux Capture & Sync'), findsOneWidget);
    expect(find.text('Glow Box'), findsNothing);

    await tester.tap(find.text('Collect').first);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Select Region'), findsAtLeastNWidgets(1));
    expect(find.text('Clipboard Snip'), findsOneWidget);
    expect(find.text('Pick Image'), findsOneWidget);
    expect(find.text('Paste text'), findsOneWidget);
    expect(find.text('Windows only'), findsNothing);

    await tester.tap(find.text('Settings').first);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Linux Desktop Pipeline'), findsOneWidget);
    expect(find.text('Layout-aware OCR'), findsOneWidget);
    expect(find.text('Noise-aware 2× OCR cleanup'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
