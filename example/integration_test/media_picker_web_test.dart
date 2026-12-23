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

  testWidgets('web capabilities never promise HEIC, pending or ordering', (
    tester,
  ) async {
    final caps = await MediaPicker.instance.capabilities;
    expect(caps.platform, 'web');
    expect(caps.canPick, isTrue);
    expect(caps.canCapture, isTrue);
    expect(caps.supportsVideo, isTrue);
    expect(caps.supportsMultiSelect, isTrue);
    expect(caps.supportsOrderedSelection, isFalse);
    expect(caps.supportsHeicOutput, isFalse);
    expect(caps.supportsWebpOutput, isTrue);
    expect(caps.supportsVideoThumbnails, isTrue);
    expect(caps.supportsVideoTrimming, isFalse);
    expect(caps.supportsPendingResult, isFalse);
    expect(caps.supportsExif, isTrue);
    expect(caps.supportsExifWrite, isFalse);
    expect(await MediaPicker.instance.capabilities, same(caps));
  });

  testWidgets('web validates options before touching the browser inputs', (
    tester,
  ) async {
    Future<void> expectInvalid(Future<Object?> Function() run) async {
      try {
        await run();
        fail('expected MediaPickerException');
      } on MediaPickerException catch (e) {
        expect(e.code, MediaPickerErrorCode.invalidOptions);
      }
    }

    await expectInvalid(
      () => pickMedia(
        const PickMediaOptions(
          processing: MediaProcessingOptions(quality: -0.1),
        ),
      ),
    );
    await expectInvalid(
      () => pickMedia(const PickMediaOptions(mediaKinds: [])),
    );
    await expectInvalid(
      () => pickMedia(const PickMediaOptions(selectionLimit: 0)),
    );
    await expectInvalid(
      () => pickMedia(
        const PickMediaOptions(processing: MediaProcessingOptions(maxWidth: 0)),
      ),
    );
    await expectInvalid(
      () => captureMedia(const CaptureMediaOptions(maxDuration: Duration.zero)),
    );
    await expectInvalid(
      () => processBytes(
        Uint8List(0),
        'png',
        const MediaProcessingOptions(quality: 2),
      ),
    );
  });

  testWidgets('web processBytes produces an in-memory blob asset', (
    tester,
  ) async {
    final png = await makePng(200, 100);
    final asset = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(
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

  testWidgets('web passthrough keeps original bytes and format', (
    tester,
  ) async {
    final png = await makePng(120, 60);
    final asset = await processBytes(png, 'png');
    expect(asset.mimeType, 'image/png');
    expect(asset.width, 120);
    expect(asset.height, 60);
    expect(asset.fileSize, png.length);
    expect(await asset.readBytes(), png);
    expect(asset.fileName, 'image.png');
  });

  testWidgets('web resize keeps PNG for original format and never upscales', (
    tester,
  ) async {
    final png = await makePng(200, 100);
    final small = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(maxWidth: 64),
    );
    expect(small.mimeType, 'image/png');
    expect(small.width, 64);
    expect(small.height, 32);

    final unchanged = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(
        maxWidth: 1000,
        maxHeight: 1000,
        format: OutputFormat.jpeg,
      ),
    );
    expect(unchanged.width, 200);
    expect(unchanged.height, 100);
    expect(unchanged.mimeType, 'image/jpeg');
  });

  testWidgets('web rejects HEIC with E_UNSUPPORTED_FORMAT', (tester) async {
    final png = await makePng(16, 16);
    for (final run in <Future<Object?> Function()>[
      () => pickMedia(
        const PickMediaOptions(
          processing: MediaProcessingOptions(format: OutputFormat.heic),
        ),
      ),
      () => captureMedia(
        const CaptureMediaOptions(
          processing: MediaProcessingOptions(format: OutputFormat.heic),
        ),
      ),
      () => processBytes(
        png,
        'png',
        const MediaProcessingOptions(format: OutputFormat.heic),
      ),
    ]) {
      await expectLater(
        run(),
        throwsA(
          isA<MediaPickerException>()
              .having(
                (e) => e.code,
                'code',
                MediaPickerErrorCode.unsupportedFormat,
              )
              .having((e) => e.isUnsupported, 'isUnsupported', isTrue),
        ),
      );
    }
  });

  testWidgets('web processFile is unsupported and points at processBytes', (
    tester,
  ) async {
    await expectLater(
      processFile('/tmp/not-a-browser-path.jpg'),
      throwsA(
        isA<MediaPickerException>()
            .having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.unsupportedOperation,
            )
            .having((e) => e.message, 'message', contains('processBytes')),
      ),
    );
  });

  testWidgets('web includeExif reports dimensions and JPEG tags survive', (
    tester,
  ) async {
    final png = await makePng(40, 30);
    final withExif = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(includeExif: true),
    );
    expect(withExif.exif, isNotNull);
    expect(withExif.exif!.width, 40);
    expect(withExif.exif!.height, 30);
    expect((await processBytes(png, 'png')).exif, isNull);
  });

  testWidgets('web supports WebP output and rejects video trimming', (
    tester,
  ) async {
    final png = await makePng(60, 30);
    final webp = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(maxWidth: 30, format: OutputFormat.webp),
    );
    expect(webp.mimeType, 'image/webp');
    expect(webp.width, 30);
    expect(webp.height, 15);
    expect(webp.fileName, endsWith('.webp'));
    final bytes = await webp.readBytes();
    expect(bytes.sublist(0, 4), [0x52, 0x49, 0x46, 0x46]);
    expect(bytes.sublist(8, 12), [0x57, 0x45, 0x42, 0x50]);

    await expectLater(
      processBytes(
        png,
        'png',
        const MediaProcessingOptions(maxVideoDuration: Duration(seconds: 2)),
      ),
      throwsA(
        isA<MediaPickerException>().having(
          (e) => e.code,
          'code',
          MediaPickerErrorCode.unsupportedOperation,
        ),
      ),
    );
  });

  testWidgets('web processUri fetches a blob URL and thumbnails images', (
    tester,
  ) async {
    final png = await makePng(160, 80);
    final source = await processBytes(png, 'png');
    final viaUri = await processUri(
      source.uri,
      const MediaProcessingOptions(maxWidth: 80, format: OutputFormat.jpeg),
    );
    expect(viaUri.mimeType, 'image/jpeg');
    expect(viaUri.width, 80);
    expect(viaUri.height, 40);

    final thumb = await generateThumbnail(source, maxDimension: 32);
    expect(thumb.sublist(0, 2), [0xFF, 0xD8]);
    expect(thumb.length, lessThan(source.fileSize));

    await deleteAsset(viaUri);
    await expectLater(
      processUri(
        'http://127.0.0.1:1/never.png',
        const MediaProcessingOptions(),
      ),
      throwsA(
        isA<MediaPickerException>().having(
          (e) => e.code,
          'code',
          MediaPickerErrorCode.processingFailed,
        ),
      ),
    );
  });

  testWidgets('web clearCache revokes object URLs and pending is null', (
    tester,
  ) async {
    final png = await makePng(20, 20);
    final a = await processBytes(png, 'png');
    final b = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(format: OutputFormat.jpeg),
    );
    expect(a.uri, startsWith('blob:'));
    expect(b.uri, startsWith('blob:'));
    final removed = await clearCache();
    expect(removed, greaterThanOrEqualTo(2));
    expect(await clearCache(), 0);
    expect(await getPendingResult(), isNull);
    expect(kIsWeb, isTrue);
  });
}
