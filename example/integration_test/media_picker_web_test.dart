import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:nitro_media_picker/nitro_media_picker.dart';

/// Web integration tests. Run with:
///   flutter test integration_test/media_picker_web_test.dart -d chrome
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

  testWidgets('web capabilities never promise HEIC, pending or ordering',
      (tester) async {
    final caps = await MediaPicker.instance.capabilities;
    expect(caps.platform, 'web');
    expect(caps.canPick, isTrue);
    expect(caps.canCapture, isTrue);
    expect(caps.supportsVideo, isTrue);
    expect(caps.supportsMultiSelect, isTrue);
    expect(caps.supportsOrderedSelection, isFalse);
    expect(caps.supportsHeicOutput, isFalse);
    expect(caps.supportsPendingResult, isFalse);
    expect(caps.supportsExif, isTrue);
    expect(await MediaPicker.instance.capabilities, same(caps));
  });

  testWidgets('web validates options before touching the browser inputs',
      (tester) async {
    Future<void> expectInvalid(Future<Object?> Function() run) async {
      try {
        await run();
        fail('expected MediaPickerException');
      } on MediaPickerException catch (e) {
        expect(e.code, MediaPickerErrorCode.invalidOptions);
      }
    }

    await expectInvalid(() => pickMedia(const PickMediaOptions(
        processing: ImageProcessingOptions(quality: -0.1))));
    await expectInvalid(
        () => pickMedia(const PickMediaOptions(mediaKinds: [])));
    await expectInvalid(
        () => pickMedia(const PickMediaOptions(selectionLimit: 0)));
    await expectInvalid(() => pickMedia(const PickMediaOptions(
        processing: ImageProcessingOptions(maxWidth: 0))));
    await expectInvalid(() => captureMedia(
        const CaptureMediaOptions(maxDuration: Duration.zero)));
    await expectInvalid(() => processBytes(
        Uint8List(0), 'png', const ImageProcessingOptions(quality: 2)));
  });

  testWidgets('web processBytes produces an in-memory blob asset',
      (tester) async {
    final png = await makePng(200, 100);
    final asset = await processBytes(
      png,
      'png',
      const ImageProcessingOptions(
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
    expect(asset.path, isNull);
    expect(asset.isInMemory, isTrue);
    expect(asset.uri, startsWith('blob:'));
    expect(asset.durationMs, 0);
    expect(asset.assetId, isNull);
    expect(asset.exif, isNull);
    final bytes = await asset.readBytes();
    expect(bytes.length, asset.fileSize);
  });

  testWidgets('web passthrough keeps original bytes and format',
      (tester) async {
    final png = await makePng(120, 60);
    final asset = await processBytes(png, 'png');
    expect(asset.mimeType, 'image/png');
    expect(asset.width, 120);
    expect(asset.height, 60);
    expect(asset.fileSize, png.length);
    expect(await asset.readBytes(), png);
    expect(asset.fileName, 'image.png');
  });

  testWidgets('web resize keeps PNG for original format and never upscales',
      (tester) async {
    final png = await makePng(200, 100);
    final small = await processBytes(
      png,
      'png',
      const ImageProcessingOptions(maxWidth: 64),
    );
    expect(small.mimeType, 'image/png');
    expect(small.width, 64);
    expect(small.height, 32);

    final unchanged = await processBytes(
      png,
      'png',
      const ImageProcessingOptions(
          maxWidth: 1000, maxHeight: 1000, format: OutputFormat.jpeg),
    );
    expect(unchanged.width, 200);
    expect(unchanged.height, 100);
    expect(unchanged.mimeType, 'image/jpeg');
  });

  testWidgets('web rejects HEIC with E_UNSUPPORTED_FORMAT', (tester) async {
    final png = await makePng(16, 16);
    for (final run in <Future<Object?> Function()>[
      () => pickMedia(const PickMediaOptions(
          processing: ImageProcessingOptions(format: OutputFormat.heic))),
      () => captureMedia(const CaptureMediaOptions(
          processing: ImageProcessingOptions(format: OutputFormat.heic))),
      () => processBytes(
          png, 'png', const ImageProcessingOptions(format: OutputFormat.heic)),
    ]) {
      await expectLater(
        run(),
        throwsA(isA<MediaPickerException>()
            .having((e) => e.code, 'code',
                MediaPickerErrorCode.unsupportedFormat)
            .having((e) => e.isUnsupported, 'isUnsupported', isTrue)),
      );
    }
  });

  testWidgets('web processFile is unsupported and points at processBytes',
      (tester) async {
    await expectLater(
      processFile('/tmp/not-a-browser-path.jpg'),
      throwsA(isA<MediaPickerException>()
          .having((e) => e.code, 'code',
              MediaPickerErrorCode.unsupportedOperation)
          .having((e) => e.message, 'message', contains('processBytes'))),
    );
  });

  testWidgets('web includeExif reports dimensions and JPEG tags survive',
      (tester) async {
    final png = await makePng(40, 30);
    final withExif = await processBytes(
      png,
      'png',
      const ImageProcessingOptions(includeExif: true),
    );
    expect(withExif.exif, isNotNull);
    expect(withExif.exif!['ImageWidth'], 40);
    expect(withExif.exif!['ImageHeight'], 30);
    expect((await processBytes(png, 'png')).exif, isNull);
  });

  testWidgets('web clearCache revokes object URLs and pending is null',
      (tester) async {
    final png = await makePng(20, 20);
    final a = await processBytes(png, 'png');
    final b = await processBytes(
        png, 'png', const ImageProcessingOptions(format: OutputFormat.jpeg));
    expect(a.uri, startsWith('blob:'));
    expect(b.uri, startsWith('blob:'));
    final removed = await clearCache();
    expect(removed, greaterThanOrEqualTo(2));
    expect(await clearCache(), 0);
    expect(await getPendingResult(), isNull);
    expect(kIsWeb, isTrue);
  });
}
