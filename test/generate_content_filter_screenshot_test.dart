import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/screens/site_blocked_screen.dart';

/// Renders the Content Filter kiosk block screen to a PNG for the README.
/// Run with: flutter test test/generate_content_filter_screenshot_test.dart
Future<void> main() async {
  testWidgets('generate Content Filter block-screen screenshot', (tester) async {
    Future<void> loadFont(String family, String path) => tester.runAsync(
          () async {
            final loader = FontLoader(family);
            loader.addFont(
                Future.value(File(path).readAsBytesSync().buffer.asByteData()));
            await loader.load();
          },
        );
    await loadFont(
        'DejaVu Sans', '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf');
    await loadFont(
        'DejaVu Sans', '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf');
    await loadFont('MaterialIcons',
        '/home/john/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');

    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final boundaryKey = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: 'DejaVu Sans'),
        home: Scaffold(
          body: RepaintBoundary(
            key: boundaryKey,
            child: const SiteBlockedScreen(
              label: 'example.com',
              rule: 'pornstar_exact',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final boundary =
        boundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final ui.Image? image = await tester.runAsync(() => boundary.toImage());
    final ByteData? byteData = await tester.runAsync<ByteData?>(
          () => image!.toByteData(format: ui.ImageByteFormat.png),
        );
    File('docs/assets/content_filter_block.png')
        .writeAsBytesSync(byteData!.buffer.asUint8List());
  });
}
