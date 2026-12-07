import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'app.dart';
import 'services/app_settings.dart';
import 'services/collection_store.dart';
import 'services/device_link.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final ingestPaths = args
      .where((a) => a.startsWith('--ingest='))
      .map((a) => a.substring('--ingest='.length).trim())
      .where((p) => p.isNotEmpty)
      .toList();

  final useLiquidGlass = !kIsWeb &&
      !Platform.environment.containsKey('FLUTTER_TEST') &&
      (Platform.isAndroid || Platform.isIOS);

  await Future.wait([
    AppSettings.instance.load(),
    CollectionStore.instance.load(),
    if (useLiquidGlass)
      LiquidGlassWidgets.initialize(
        enablePerformanceMonitor: false,
        warmUpMode: GlassWarmUpMode.auto,
      ),
  ]);

  if (ingestPaths.isNotEmpty) {
    await DeviceLink.instance.initializePipeline(
      initialIngestPaths: ingestPaths,
    );
  } else {
    unawaited(
      DeviceLink.instance.initializePipeline(
        initialIngestPaths: ingestPaths,
      ),
    );
  }

  runApp(const IrisLinkApp());
}
