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

  String hostPlatform() {
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isWindows) return 'windows';
    return 'linux';
  }

  testWidgets('capabilities describe the current backend', (tester) async {
    final caps = await MediaPicker.instance.capabilities;
    expect(caps.platform, hostPlatform());
    expect(caps.canPick, isTrue);
    expect(caps.supportsVideo, isTrue);
    expect(caps.supportsMultiSelect, isTrue);
    expect(caps.supportsOrderedSelection, isFalse);
    expect(caps.supportsHeicOutput, Platform.isMacOS || Platform.isIOS);
    expect(caps.supportsPendingResult, Platform.isAndroid);
    expect(caps.supportsExif, !Platform.isLinux);
    // Cached on second read.
    expect(await MediaPicker.instance.capabilities, same(caps));
  });

  testWidgets('option validation rejects bad values', (tester) async {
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
    await expectInvalid(() => pickMedia(const PickMediaOptions(
        processing: ImageProcessingOptions(quality: 2))));
    await expectInvalid(
        () => pickMedia(const PickMediaOptions(mediaKinds: [])));
    await expectInvalid(
        () => pickMedia(const PickMediaOptions(selectionLimit: 0)));
    await expectInvalid(() => pickMedia(const PickMediaOptions(
        processing: ImageProcessingOptions(maxWidth: 0))));
    await expectInvalid(() => pickMedia(const PickMediaOptions(
        processing: ImageProcessingOptions(maxHeight: -5))));
    await expectInvalid(
        () => captureMedia(const CaptureMediaOptions(maxDuration: Duration.zero)));
    await expectInvalid(() => captureMedia(const CaptureMediaOptions(
        processing: ImageProcessingOptions(quality: 1.5))));
    await expectInvalid(() => captureMedia(const CaptureMediaOptions(
        processing: ImageProcessingOptions(maxWidth: -1))));
    await expectInvalid(() => processBytes(
        Uint8List(0), 'png', const ImageProcessingOptions(quality: 9)));
    await expectInvalid(() => processFile('/tmp/x.png',
        const ImageProcessingOptions(maxHeight: 0)));
  });

  testWidgets('processBytes resizes and re-encodes PNG to JPEG',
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
    expect(asset.durationMs, 0);
    expect(asset.assetId, isNull);
    expect(asset.exif, isNull);
    expect(asset.path, isNotNull);
    expect(asset.isInMemory, isFalse);
    expect(File(asset.path!).existsSync(), isTrue);
    expect(File(asset.path!).lengthSync(), asset.fileSize);
    expect(asset.uri, startsWith('file://'));
    expect(Uri.parse(asset.uri).toFilePath(), asset.path);
    expect((await asset.readBytes()).length, asset.fileSize);
  });

  testWidgets('original format with no size limit copies bytes untouched',
      (tester) async {
    final png = await makePng(120, 60);
    final asset = await processBytes(png, 'png');
    expect(asset.mimeType, 'image/png');
    expect(asset.width, 120);
    expect(asset.height, 60);
    expect(asset.fileSize, png.length);
    expect(File(asset.path!).readAsBytesSync(), png);
  });

  testWidgets('original format keeps PNG when resizing and never upscales',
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

    final unchangedDims = await processBytes(
      png,
      'png',
      const ImageProcessingOptions(
          maxWidth: 1000, maxHeight: 1000, format: OutputFormat.jpeg),
    );
    expect(unchangedDims.width, 200);
    expect(unchangedDims.height, 100);
    expect(unchangedDims.mimeType, 'image/jpeg');

    final pngAgain = await processBytes(
      png,
      'png',
      const ImageProcessingOptions(maxHeight: 50, format: OutputFormat.png),
    );
    expect(pngAgain.mimeType, 'image/png');
    expect(pngAgain.width, 100);
    expect(pngAgain.height, 50);
  });

  testWidgets('HEIC output matches the reported capability', (tester) async {
    final caps = await MediaPicker.instance.capabilities;
    final png = await makePng(64, 32);
    if (caps.supportsHeicOutput) {
      final heic = await processBytes(
        png,
        'png',
        const ImageProcessingOptions(format: OutputFormat.heic),
      );
      expect(heic.mimeType, 'image/heic');
      expect(heic.fileName, endsWith('.heic'));
      expect(File(heic.path!).existsSync(), isTrue);
    } else {
      await expectLater(
        processBytes(
          png,
          'png',
          const ImageProcessingOptions(format: OutputFormat.heic),
        ),
        throwsA(isA<MediaPickerException>().having(
            (e) => e.code, 'code', MediaPickerErrorCode.unsupportedFormat)),
      );
      await expectLater(
        pickMedia(const PickMediaOptions(
          processing: ImageProcessingOptions(format: OutputFormat.heic),
        )),
        throwsA(isA<MediaPickerException>().having(
            (e) => e.code, 'code', MediaPickerErrorCode.unsupportedFormat)),
      );
    }
  });

  testWidgets('includeExif returns metadata and strips it when false',
      (tester) async {
    final png = await makePng(40, 30);
    final withExif = await processBytes(
      png,
      'png',
      const ImageProcessingOptions(includeExif: true),
    );
    expect(withExif.exif, isNotNull);
    expect(withExif.exif, isA<Map<String, dynamic>>());
    // Apple reports PixelWidth/PixelHeight; Android only reports tags present
    // in the source (a generated PNG has none).
    if (withExif.exif!.containsKey('PixelWidth')) {
      expect(withExif.exif!['PixelWidth'], 40);
      expect(withExif.exif!['PixelHeight'], 30);
    }

    final withoutExif = await processBytes(png, 'png');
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
      const ImageProcessingOptions(maxHeight: 50, format: OutputFormat.jpeg),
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
    final a = await processBytes(png, 'png');
    final b = await processBytes(
        png, 'png', const ImageProcessingOptions(format: OutputFormat.jpeg));
    expect(File(a.path!).existsSync(), isTrue);
    expect(File(b.path!).existsSync(), isTrue);

    final removed = await clearCache();
    expect(removed, greaterThanOrEqualTo(2));
    expect(File(a.path!).existsSync(), isFalse);
    expect(File(b.path!).existsSync(), isFalse);
    expect(await clearCache(), 0);
  });

  testWidgets('pending result is null without a pending pick', (tester) async {
    final sw = Stopwatch()..start();
    expect(await getPendingResult(timeout: const Duration(seconds: 30)), isNull);
    expect(sw.elapsed, lessThan(const Duration(seconds: 2)));

    final fake = _RecordingPlatform();
    final picker = MediaPicker(platform: fake);
    final result = await picker.capture(const CaptureMediaOptions(
      kind: MediaKind.video,
      maxDuration: Duration(seconds: 8),
      processing: ImageProcessingOptions(maxWidth: 640),
    ));
    expect(result.single!.fileName, 'fake.jpg');
    expect(fake.lastCapture!.maxDuration, const Duration(seconds: 8));
    expect(fake.lastCapture!.processing.maxWidth, 640);
  });
}

class _RecordingPlatform implements MediaPickerPlatform {
  CaptureMediaOptions? lastCapture;

  @override
  Future<MediaPickerCapabilities> capabilities() async =>
      const MediaPickerCapabilities(
        platform: 'fake',
        canPick: true,
        canCapture: true,
        supportsVideo: true,
        supportsMultiSelect: false,
        supportsOrderedSelection: false,
        supportsHeicOutput: false,
        supportsPendingResult: false,
        supportsExif: false,
      );

  @override
  Future<PickResult> captureMedia(CaptureMediaOptions options) async {
    lastCapture = options;
    return PickResult.picked([
      const PickedAsset(
        path: '/tmp/fake.jpg',
        uri: 'file:///tmp/fake.jpg',
        kind: MediaKind.image,
        mimeType: 'image/jpeg',
        width: 10,
        height: 10,
        fileSize: 1,
        fileName: 'fake.jpg',
      ),
    ]);
  }

  @override
  Future<PickResult> pickMedia(PickMediaOptions options) async =>
      const PickResult.canceled();

  @override
  bool get hasPendingPick => false;

  @override
  Future<PickResult?> takePendingResult(Duration timeout) async => null;

  @override
  Future<int> clearCache() async => 0;

  @override
  Future<PickedAsset> processFile(
          String path, ImageProcessingOptions options) async =>
      throw UnimplementedError();

  @override
  Future<PickedAsset> processBytes(Uint8List data, String fileExtension,
          ImageProcessingOptions options) async =>
      throw UnimplementedError();
}
