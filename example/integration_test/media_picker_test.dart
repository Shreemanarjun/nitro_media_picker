import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:nitro_media_picker/nitro_media_picker.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<Uint8List> makePng(int width, int height) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint()..color = const Color(0xFF3366CC),
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    return data!.buffer.asUint8List();
  }

  testWidgets('option validation rejects bad values', (tester) async {
    Future<void> expectInvalid(Future<Object?> Function() run) async {
      try {
        await run();
        fail('expected MediaPickerException');
      } on MediaPickerException catch (e) {
        expect(e.code, MediaPickerErrorCode.invalidOptions);
      }
    }

    await expectInvalid(() => pickMedia(const PickMediaOptions(quality: -0.1)));
    await expectInvalid(() => pickMedia(const PickMediaOptions(quality: 2)));
    await expectInvalid(
        () => pickMedia(const PickMediaOptions(mediaKinds: [])));
    await expectInvalid(
        () => pickMedia(const PickMediaOptions(selectionLimit: -1)));
    await expectInvalid(() => pickMedia(const PickMediaOptions(maxWidth: -5)));
    await expectInvalid(() => pickMedia(const PickMediaOptions(maxHeight: -5)));
    await expectInvalid(
        () => captureMedia(const CaptureMediaOptions(maxDuration: -1)));
    await expectInvalid(
        () => captureMedia(const CaptureMediaOptions(quality: 1.5)));
    await expectInvalid(() => captureMedia(const CaptureMediaOptions(maxWidth: -1)));
    await expectInvalid(
        () => processEncodedImage(Uint8List(0), 'png', const PickMediaOptions(quality: 9)));
  });

  testWidgets('processEncodedImage resizes and re-encodes PNG to JPEG',
      (tester) async {
    final png = await makePng(200, 100);
    final asset = await processEncodedImage(
      png,
      'png',
      const PickMediaOptions(
        maxWidth: 100,
        quality: 0.9,
        format: OutputFormat.jpeg,
      ),
    );
    expect(asset.kind, MediaKind.image);
    expect(asset.mimeType, 'image/jpeg');
    expect(asset.width, 100);
    expect(asset.height, 50);
    expect(asset.fileName, endsWith('.jpg'));
    expect(asset.fileSize, greaterThan(0));
    expect(asset.durationMs, 0);
    expect(asset.assetId, isNull);
    expect(asset.exif, isNull);
    expect(File(asset.path).existsSync(), isTrue);
    expect(File(asset.path).lengthSync(), asset.fileSize);
    expect(asset.uri, startsWith('file://'));
    expect(Uri.parse(asset.uri).toFilePath(), asset.path);
  });

  testWidgets('original format with no size limit copies bytes untouched',
      (tester) async {
    final png = await makePng(120, 60);
    final asset = await processEncodedImage(png, 'png');
    expect(asset.mimeType, 'image/png');
    expect(asset.width, 120);
    expect(asset.height, 60);
    expect(asset.fileSize, png.length);
    expect(File(asset.path).readAsBytesSync(), png);
  });

  testWidgets('original format keeps PNG when resizing and never upscales',
      (tester) async {
    final png = await makePng(200, 100);

    final small = await processEncodedImage(
      png,
      'png',
      const PickMediaOptions(maxWidth: 64, format: OutputFormat.original),
    );
    expect(small.mimeType, 'image/png');
    expect(small.width, 64);
    expect(small.height, 32);

    final unchangedDims = await processEncodedImage(
      png,
      'png',
      const PickMediaOptions(maxWidth: 1000, maxHeight: 1000, format: OutputFormat.jpeg),
    );
    expect(unchangedDims.width, 200);
    expect(unchangedDims.height, 100);
    expect(unchangedDims.mimeType, 'image/jpeg');

    final pngAgain = await processEncodedImage(
      png,
      'png',
      const PickMediaOptions(maxHeight: 50, format: OutputFormat.png),
    );
    expect(pngAgain.mimeType, 'image/png');
    expect(pngAgain.width, 100);
    expect(pngAgain.height, 50);
  });

  testWidgets('includeExif returns metadata and strips it when false',
      (tester) async {
    final png = await makePng(40, 30);
    final withExif = await processEncodedImage(
      png,
      'png',
      const PickMediaOptions(includeExif: true),
    );
    expect(withExif.exif, isNotNull);
    expect(withExif.exif, isA<Map<String, dynamic>>());
    expect(withExif.exif!['PixelWidth'], 40);
    expect(withExif.exif!['PixelHeight'], 30);

    final withoutExif = await processEncodedImage(png, 'png');
    expect(withoutExif.exif, isNull);
  });

  testWidgets('processFile processes a copy and never touches the original',
      (tester) async {
    final png = await makePng(200, 100);
    final dir = await Directory.systemTemp.createTemp('mmp_test_');
    addTearDown(() => dir.delete(recursive: true));
    final source = File('${dir.path}/source.png');
    await source.writeAsBytes(png);

    final asset = await processFile(
      source.path,
      const PickMediaOptions(maxHeight: 50, format: OutputFormat.jpeg),
    );
    expect(asset.width, 100);
    expect(asset.height, 50);
    expect(asset.mimeType, 'image/jpeg');
    expect(asset.path, isNot(source.path));
    expect(asset.path, contains('nitro_media_picker'));
    expect(await source.readAsBytes(), png);
  });

  testWidgets('processFile rejects a missing file', (tester) async {
    try {
      await processFile('/definitely/not/here.jpg');
      fail('expected MediaPickerException');
    } on MediaPickerException catch (e) {
      expect(e.code, MediaPickerErrorCode.processingFailed);
    }
  });

  testWidgets('clearCache removes generated files and is idempotent',
      (tester) async {
    final png = await makePng(30, 30);
    final a = await processEncodedImage(png, 'png');
    final b = await processEncodedImage(png, 'png', const PickMediaOptions(format: OutputFormat.jpeg));
    expect(File(a.path).existsSync(), isTrue);
    expect(File(b.path).existsSync(), isTrue);

    final removed = await clearCache();
    expect(removed, greaterThanOrEqualTo(2));
    expect(File(a.path).existsSync(), isFalse);
    expect(File(b.path).existsSync(), isFalse);
    expect(await clearCache(), 0);
  });

  testWidgets('pending result and camera availability respond sensibly',
      (tester) async {
    expect(await getPendingResult(), isNull);
    expect(isCameraAvailable(), isA<bool>());
  });
}
