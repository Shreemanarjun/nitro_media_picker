import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:nitro_media_picker/gallery.dart';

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

  Future<Uint8List> makeJpeg(int width, int height) async {
    final png = await makePng(width, height);
    final jpeg = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(format: OutputFormat.jpeg, quality: 1.0),
    );
    return jpeg.readBytes();
  }

  /// Splices an APP1 Exif segment (Make = [make]) into a valid JPEG.
  Uint8List withExifMake(Uint8List jpeg, String make) {
    final ascii = make.codeUnits.followedBy([0]).toList();
    final tiff = <int>[];
    void u16(int v) => tiff.addAll([v & 0xFF, (v >> 8) & 0xFF]);
    void u32(int v) => tiff.addAll([
      v & 0xFF,
      (v >> 8) & 0xFF,
      (v >> 16) & 0xFF,
      (v >> 24) & 0xFF,
    ]);
    tiff.addAll([0x49, 0x49]); // little endian
    u16(42);
    u32(8); // IFD0 offset
    u16(1); // one entry
    u16(0x010F); // Make
    u16(2); // ASCII
    u32(ascii.length);
    u32(8 + 2 + 12 + 4); // value offset
    u32(0); // next IFD
    tiff.addAll(ascii);
    final payload = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00, ...tiff];
    final len = payload.length + 2;
    final app1 = [0xFF, 0xE1, (len >> 8) & 0xFF, len & 0xFF, ...payload];
    return Uint8List.fromList([0xFF, 0xD8, ...app1, ...jpeg.skip(2)]);
  }

  Uint8List animatedGif() => Uint8List.fromList([
    ...'GIF89a'.codeUnits,
    1,
    0,
    1,
    0,
    0x80,
    0,
    0,
    0,
    0,
    0,
    255,
    255,
    255,
    0x21,
    0xF9,
    0x04,
    0x00,
    0x00,
    0x00,
    0x00,
    0x00,
    0x2C,
    0,
    0,
    0,
    0,
    1,
    0,
    1,
    0,
    0,
    0x02,
    0x02,
    0x44,
    0x01,
    0x00,
    0x21,
    0xF9,
    0x04,
    0x00,
    0x0A,
    0x00,
    0x00,
    0x00,
    0x2C,
    0,
    0,
    0,
    0,
    1,
    0,
    1,
    0,
    0,
    0x02,
    0x02,
    0x44,
    0x01,
    0x00,
    0x3B,
  ]);

  Future<({int width, int height})> decodeSize(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final size = (width: image.width, height: image.height);
    image.dispose();
    codec.dispose();
    return size;
  }

  Future<Uint8List> videoFixture() async {
    final data = await rootBundle.load('assets/test_clip.mp4');
    return data.buffer.asUint8List();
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
    expect(caps.supportsHeicOutput, Platform.isMacOS || Platform.isIOS);
    expect(caps.supportsWebpOutput, Platform.isAndroid);
    expect(
      caps.supportsVideoThumbnails,
      Platform.isMacOS || Platform.isIOS || Platform.isAndroid,
    );
    expect(
      caps.supportsVideoTrimming,
      Platform.isMacOS || Platform.isIOS || Platform.isAndroid,
    );
    expect(caps.supportsPendingResult, Platform.isAndroid);
    expect(caps.supportsExif, !Platform.isLinux);
    expect(
      caps.supportsExifWrite,
      Platform.isMacOS || Platform.isIOS || Platform.isAndroid,
    );
    expect(caps.supportsSaveToGallery, Platform.isAndroid);
    expect(caps.supportsOrderedSelection, Platform.isIOS);
    // Cached on second read.
    expect(await MediaPicker.instance.capabilities, same(caps));
    // refresh returns an equal capability set.
    expect(await MediaPicker.instance.refreshCapabilities(), caps);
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

    await expectInvalid(
      () => pickMedia(
        const PickMediaOptions(
          processing: MediaProcessingOptions(quality: -0.1),
        ),
      ),
    );
    await expectInvalid(
      () => pickMedia(
        const PickMediaOptions(processing: MediaProcessingOptions(quality: 2)),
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
      () => pickMedia(
        const PickMediaOptions(
          processing: MediaProcessingOptions(maxHeight: -5),
        ),
      ),
    );
    await expectInvalid(
      () => pickMedia(
        const PickMediaOptions(
          processing: MediaProcessingOptions(maxVideoDuration: Duration.zero),
        ),
      ),
    );
    await expectInvalid(
      () => captureMedia(const CaptureMediaOptions(maxDuration: Duration.zero)),
    );
    await expectInvalid(
      () => captureMedia(
        const CaptureMediaOptions(
          processing: MediaProcessingOptions(quality: 1.5),
        ),
      ),
    );
    await expectInvalid(
      () => captureMedia(
        const CaptureMediaOptions(
          processing: MediaProcessingOptions(maxWidth: -1),
        ),
      ),
    );
    await expectInvalid(
      () => processBytes(
        Uint8List(0),
        'png',
        const MediaProcessingOptions(quality: 9),
      ),
    );
    await expectInvalid(
      () =>
          processFile('/tmp/x.png', const MediaProcessingOptions(maxHeight: 0)),
    );
    await expectInvalid(
      () => generateThumbnail(
        PickedAsset(
          path: '/tmp/x.png',
          uri: 'file:///tmp/x.png',
          kind: MediaKind.image,
          mimeType: 'image/png',
          width: 1,
          height: 1,
          fileSize: 1,
          fileName: 'x.png',
        ),
        maxDimension: 0,
      ),
    );
  });

  testWidgets('processBytes resizes and re-encodes PNG to JPEG', (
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
    expect(asset.extension, 'jpg');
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

  testWidgets('openRead streams file chunks and readRange slices them', (
    tester,
  ) async {
    final png = await makePng(160, 80);
    final asset = await processBytes(png, 'png');
    final expected = await asset.readBytes();
    expect(expected, png);
    expect(expected.length, greaterThan(64));

    final chunks = await asset.openRead(chunkSize: 64).toList();
    expect(chunks.length, greaterThan(1));
    expect(chunks.every((c) => c.length <= 64), isTrue);
    expect(chunks.expand((c) => c), expected);

    final rangeEnd = expected.length < 300 ? expected.length - 1 : 300;
    expect(rangeEnd, greaterThan(17));
    final ranged = await asset
        .openRead(start: 17, end: rangeEnd, chunkSize: 32)
        .toList();
    expect(ranged.every((c) => c.length <= 32), isTrue);
    expect(ranged.expand((c) => c), expected.sublist(17, rangeEnd));
    expect(await asset.readRange(17, rangeEnd), expected.sublist(17, rangeEnd));
    expect(await asset.readRange(expected.length), isEmpty);
    expect(await asset.openRead(start: expected.length).toList(), isEmpty);
  });

  testWidgets('importMedia handles bytes, path and uri sources', (
    tester,
  ) async {
    final png = await makePng(64, 32);
    final bytesAsset = await importMedia(BytesMediaSource(png, 'png'));
    expect(bytesAsset.mimeType, 'image/png');
    expect(bytesAsset.width, 64);
    expect(bytesAsset.height, 32);
    expect(await bytesAsset.readBytes(), png);

    final path = bytesAsset.path!;
    final pathAsset = await importMedia(PathMediaSource(path));
    expect(pathAsset.mimeType, 'image/png');
    expect(await pathAsset.readBytes(), png);

    final uriAsset = await importMedia(
      UriMediaSource(Uri.file(path).toString()),
    );
    expect(uriAsset.mimeType, 'image/png');
    expect(await uriAsset.readBytes(), png);

    final resized = await importMedia(
      BytesMediaSource(png, 'png'),
      const MediaProcessingOptions(maxWidth: 32, format: OutputFormat.jpeg),
    );
    expect(resized.mimeType, 'image/jpeg');
    expect(resized.width, 32);
    expect(resized.height, 16);
  });

  testWidgets('original format with no size limit copies bytes untouched', (
    tester,
  ) async {
    final png = await makePng(120, 60);
    final asset = await processBytes(png, 'png');
    expect(asset.mimeType, 'image/png');
    expect(asset.width, 120);
    expect(asset.height, 60);
    expect(asset.fileSize, png.length);
    expect(File(asset.path!).readAsBytesSync(), png);
  });

  testWidgets('original format keeps PNG when resizing and never upscales', (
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

    final unchangedDims = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(
        maxWidth: 1000,
        maxHeight: 1000,
        format: OutputFormat.jpeg,
      ),
    );
    expect(unchangedDims.width, 200);
    expect(unchangedDims.height, 100);
    expect(unchangedDims.mimeType, 'image/jpeg');

    final pngAgain = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(maxHeight: 50, format: OutputFormat.png),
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
        const MediaProcessingOptions(format: OutputFormat.heic),
      );
      expect(heic.mimeType, 'image/heic');
      expect(heic.fileName, endsWith('.heic'));
      expect(File(heic.path!).existsSync(), isTrue);
    } else {
      await expectLater(
        processBytes(
          png,
          'png',
          const MediaProcessingOptions(format: OutputFormat.heic),
        ),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedFormat,
          ),
        ),
      );
      await expectLater(
        pickMedia(
          const PickMediaOptions(
            processing: MediaProcessingOptions(format: OutputFormat.heic),
          ),
        ),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedFormat,
          ),
        ),
      );
    }
  });

  testWidgets('WebP output matches the reported capability', (tester) async {
    final caps = await MediaPicker.instance.capabilities;
    final png = await makePng(64, 32);
    if (caps.supportsWebpOutput) {
      final webp = await processBytes(
        png,
        'png',
        const MediaProcessingOptions(format: OutputFormat.webp, quality: 0.8),
      );
      expect(webp.mimeType, 'image/webp');
      expect(webp.fileName, endsWith('.webp'));
      expect(webp.width, 64);
      expect(webp.height, 32);
      final bytes = await webp.readBytes();
      expect(bytes.sublist(0, 4), [0x52, 0x49, 0x46, 0x46]); // RIFF
      expect(bytes.sublist(8, 12), [0x57, 0x45, 0x42, 0x50]); // WEBP
    } else {
      await expectLater(
        processBytes(
          png,
          'png',
          const MediaProcessingOptions(format: OutputFormat.webp),
        ),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedFormat,
          ),
        ),
      );
      await expectLater(
        pickMedia(
          const PickMediaOptions(
            processing: MediaProcessingOptions(format: OutputFormat.webp),
          ),
        ),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedFormat,
          ),
        ),
      );
      await expectLater(
        processFile(
          '/tmp/not-reached.png',
          const MediaProcessingOptions(format: OutputFormat.webp),
        ),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedFormat,
          ),
        ),
      );
    }
  });

  testWidgets('includeExif returns typed metadata and strips it when false', (
    tester,
  ) async {
    final png = await makePng(40, 30);
    final withExif = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(includeExif: true),
    );
    expect(withExif.exif, isNotNull);
    expect(withExif.exif, isA<ExifMetadata>());
    // Apple reports PixelWidth/PixelHeight; Android only reports tags present
    // in the source (a generated PNG has none).
    if (withExif.exif!.width != null) {
      expect(withExif.exif!.width, 40);
      expect(withExif.exif!.height, 30);
    }
    final withoutExif = await processBytes(png, 'png');
    expect(withoutExif.exif, isNull);
  });

  testWidgets('includeExif writes metadata into re-encoded JPEGs', (
    tester,
  ) async {
    final caps = await MediaPicker.instance.capabilities;
    if (!caps.supportsExifWrite || !caps.supportsExif) return;
    final jpeg = withExifMake(await makeJpeg(120, 80), 'NitroTest');
    final reencoded = await processBytes(
      jpeg,
      'jpg',
      const MediaProcessingOptions(
        maxWidth: 60,
        format: OutputFormat.jpeg,
        includeExif: true,
      ),
    );
    expect(reencoded.width, 60);
    expect(reencoded.height, 40);
    expect(reencoded.exif!.make, 'NitroTest');
    // Read the written file back through the decoder to prove the metadata
    // was stored in the output bytes, not just echoed in the result map.
    final readBack = await processBytes(
      await reencoded.readBytes(),
      'jpg',
      const MediaProcessingOptions(includeExif: true),
    );
    expect(readBack.exif!.make, 'NitroTest');
    expect(readBack.exif!.width, 60);
    expect(readBack.exif!.height, 40);
  });

  testWidgets('processFile processes a copy and never touches the original', (
    tester,
  ) async {
    final png = await makePng(200, 100);
    final dir = await Directory.systemTemp.createTemp('mmp_test_');
    addTearDown(() => dir.delete(recursive: true));
    final source = File('${dir.path}/source.png');
    await source.writeAsBytes(png);

    final asset = await processFile(
      source.path,
      const MediaProcessingOptions(maxHeight: 50, format: OutputFormat.jpeg),
    );
    expect(asset.width, 100);
    expect(asset.height, 50);
    expect(asset.mimeType, 'image/jpeg');
    expect(asset.path, isNot(source.path));
    expect(asset.path, contains('nitro_media_picker'));
    expect(await source.readAsBytes(), png);

    // processUri accepts file:// URIs and bare paths on native platforms.
    final viaUri = await processUri(
      Uri.file(source.path).toString(),
      const MediaProcessingOptions(maxWidth: 50),
    );
    expect(viaUri.width, 50);
    expect(viaUri.height, 25);
    await expectLater(
      processUri('https://example.com/a.jpg'),
      throwsA(
        isA<MediaPickerException>().having(
          (e) => e.code,
          'code',
          MediaPickerErrorCode.unsupportedOperation,
        ),
      ),
    );
  });

  testWidgets('processFile rejects a missing file', (tester) async {
    try {
      await processFile('/definitely/not/here.jpg');
      fail('expected MediaPickerException');
    } on MediaPickerException catch (e) {
      expect(e.code, MediaPickerErrorCode.processingFailed);
      expect(e.cause, isNotNull);
      expect(e.isUnsupported, isFalse);
    }
  });

  testWidgets('clearCache removes generated files and is idempotent', (
    tester,
  ) async {
    final png = await makePng(30, 30);
    final a = await processBytes(png, 'png');
    final b = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(format: OutputFormat.jpeg),
    );
    expect(File(a.path!).existsSync(), isTrue);
    expect(File(b.path!).existsSync(), isTrue);

    final removed = await clearCache();
    expect(removed, greaterThanOrEqualTo(2));
    expect(File(a.path!).existsSync(), isFalse);
    expect(File(b.path!).existsSync(), isFalse);
    expect(await clearCache(), 0);
  });

  testWidgets('deleteAsset and saveAsset manage individual assets', (
    tester,
  ) async {
    final png = await makePng(20, 20);
    final asset = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(format: OutputFormat.jpeg),
    );
    final dir = await Directory.systemTemp.createTemp('mmp_save_');
    addTearDown(() => dir.delete(recursive: true));
    final saved = '${dir.path}/nested/saved.jpg';

    await saveAsset(asset, path: saved);
    expect(File(saved).existsSync(), isTrue);
    expect(await File(saved).length(), asset.fileSize);
    expect(File(asset.path!).existsSync(), isTrue);
    await expectLater(
      saveAsset(asset),
      throwsA(
        isA<MediaPickerException>().having(
          (e) => e.code,
          'code',
          MediaPickerErrorCode.invalidOptions,
        ),
      ),
    );

    await deleteAsset(asset);
    expect(File(asset.path!).existsSync(), isFalse);
    await deleteAsset(asset); // idempotent
    // The saved copy is independent of the cache asset.
    expect(File(saved).existsSync(), isTrue);
  });

  testWidgets('pruneCache enforces size limits and frees cache files', (
    tester,
  ) async {
    await clearCache();
    final png = await makePng(64, 64);
    final a = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(format: OutputFormat.jpeg),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final b = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(format: OutputFormat.jpeg),
    );
    final bySize = await pruneCache(maxBytes: b.fileSize);
    expect(bySize.removedFiles, 1);
    expect(bySize.freedBytes, a.fileSize);
    expect(File(a.path!).existsSync(), isFalse);
    expect(File(b.path!).existsSync(), isTrue);

    await Future<void>.delayed(const Duration(milliseconds: 50));
    final byAge = await pruneCache(maxAge: const Duration(milliseconds: 25));
    expect(byAge.removedFiles, 1);
    expect(byAge.freedBytes, b.fileSize);
    expect(await clearCache(), 0);

    // maxBytes: 0 clears everything and reports reclaimed bytes.
    final c = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(format: OutputFormat.jpeg),
    );
    final all = await pruneCache(maxBytes: 0);
    expect(all.removedFiles, 1);
    expect(all.freedBytes, c.fileSize);
    expect(await clearCache(), 0);

    await expectLater(
      pruneCache(),
      throwsA(
        isA<MediaPickerException>().having(
          (e) => e.code,
          'code',
          MediaPickerErrorCode.invalidOptions,
        ),
      ),
    );
  });

  testWidgets('saveToGallery matches the reported capability', (tester) async {
    final caps = await MediaPicker.instance.capabilities;
    final png = await makePng(48, 48);
    final asset = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(format: OutputFormat.jpeg),
    );
    if (caps.supportsSaveToGallery) {
      expect(await saveToGallery(asset), isTrue);
    } else {
      await expectLater(
        saveToGallery(asset),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedOperation,
          ),
        ),
      );
    }
  });

  testWidgets('progress stream reports processing and completion', (
    tester,
  ) async {
    expect(await cancelActivePicker(), isFalse);
    final events = <PickProgress>[];
    final sub = progress.listen(events.add);
    final png = await makePng(32, 24);
    await processBytes(
      png,
      'png',
      const MediaProcessingOptions(format: OutputFormat.jpeg),
    );
    // Give the native stream a moment to deliver queued events.
    for (
      var i = 0;
      i < 20 && !events.any((e) => e.stage == PickStage.completed);
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    await sub.cancel();
    expect(
      events.map((e) => e.stage),
      containsAllInOrder([PickStage.processing, PickStage.completed]),
    );
    expect(events.last.total, 1);
    expect(events.last.completed, 1);
  });

  testWidgets(
    'generateThumbnail downscales images and cleans up its temp file',
    (tester) async {
      final png = await makePng(200, 100);
      await processBytes(png, 'png');
      expect(await clearCache(), greaterThanOrEqualTo(1));
      final source2 = await processBytes(png, 'png');

      final bytes = await generateThumbnail(source2, maxDimension: 64);
      expect(bytes.sublist(0, 2), [0xFF, 0xD8]); // JPEG SOI
      final size = await decodeSize(bytes);
      expect(size.width, 64);
      expect(size.height, 32);
      // The intermediate thumbnail file was deleted: only source2 is left.
      expect(await clearCache(), 1);
      expect(File(source2.path!).existsSync(), isFalse);
    },
  );

  testWidgets('video processing, trimming and thumbnails follow capabilities', (
    tester,
  ) async {
    final caps = await MediaPicker.instance.capabilities;
    final videoBytes = await videoFixture();
    final dir = await Directory.systemTemp.createTemp('mmp_video_');
    addTearDown(() => dir.delete(recursive: true));
    final source = File('${dir.path}/clip.mp4');
    await source.writeAsBytes(videoBytes);

    final full = await processFile(source.path);
    expect(full.kind, MediaKind.video);
    expect(full.mimeType, 'video/mp4');
    expect(full.width, 160);
    expect(full.height, 120);
    expect(full.durationMs, greaterThan(1800));
    expect(full.fileSize, greaterThan(0));

    final limit = const MediaProcessingOptions(
      maxVideoDuration: Duration(milliseconds: 1200),
    );
    if (caps.supportsVideoTrimming) {
      final trimmed = await processFile(source.path, limit);
      expect(trimmed.kind, MediaKind.video);
      expect(trimmed.durationMs, greaterThan(0));
      expect(trimmed.durationMs, lessThan(full.durationMs));
      expect(trimmed.width, 160);
      expect(trimmed.height, 120);
      expect(File(trimmed.path!).lengthSync(), trimmed.fileSize);
    } else {
      await expectLater(
        processFile(source.path, limit),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedOperation,
          ),
        ),
      );
    }

    if (caps.supportsVideoThumbnails) {
      final thumb = await generateThumbnail(
        full,
        maxDimension: 64,
        at: const Duration(milliseconds: 500),
      );
      expect(thumb.sublist(0, 2), [0xFF, 0xD8]); // JPEG SOI
      final size = await decodeSize(thumb);
      expect(size.width, 64);
      expect(size.height, 48);
    } else {
      await expectLater(
        generateThumbnail(full),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedOperation,
          ),
        ),
      );
    }
  });

  testWidgets('large images stay within the Android bitmap budget', (
    tester,
  ) async {
    if (!Platform.isAndroid) return;
    final data = await rootBundle.load('assets/large_6000x5000.jpg');
    final bytes = data.buffer.asUint8List();
    final asset = await processBytes(
      bytes,
      'jpg',
      const MediaProcessingOptions(format: OutputFormat.jpeg, quality: 0.85),
    );
    // 30 MP source exceeds the 24 MP decoded-bitmap budget, so the decoder
    // sub-samples to 3000x2500 instead of allocating a full ARGB bitmap.
    expect(asset.width, 3000);
    expect(asset.height, 2500);
    expect(File(asset.path!).lengthSync(), asset.fileSize);
    expect(asset.fileSize, greaterThan(0));
  });

  testWidgets('rich processing options crop, fit and strip metadata', (
    tester,
  ) async {
    final png = await makePng(200, 100);
    final shortened = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(
        maxDimension: 100,
        format: OutputFormat.jpeg,
      ),
    );
    expect([shortened.width, shortened.height], [100, 50]);

    final square = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(aspectRatio: 1, format: OutputFormat.jpeg),
    );
    expect([square.width, square.height], [100, 100]);

    final cropped = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(
        crop: CropRect(left: 0, top: 0, right: 0.5, bottom: 0.5),
        format: OutputFormat.jpeg,
      ),
    );
    expect([cropped.width, cropped.height], [100, 50]);

    final covered = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(
        maxWidth: 80,
        maxHeight: 80,
        fit: ImageFit.cover,
        format: OutputFormat.jpeg,
      ),
    );
    expect([covered.width, covered.height], [80, 80]);

    final jpeg = await makeJpeg(64, 32);
    final withExif = withExifMake(jpeg, 'NitroTest');
    final kept = await processBytes(
      withExif,
      'jpg',
      const MediaProcessingOptions(includeExif: true),
    );
    expect(kept.exif?.make, 'NitroTest');
    expect(await kept.readBytes(), withExif);

    final stripped = await processBytes(
      withExif,
      'jpg',
      const MediaProcessingOptions(includeExif: true, stripMetadata: true),
    );
    expect(stripped.exif?.make, 'NitroTest');
    final out = await stripped.readBytes();
    final reread = await processBytes(
      out,
      'jpg',
      const MediaProcessingOptions(includeExif: true),
    );
    expect(reread.exif?.make, isNot('NitroTest'));
    await deleteAsset(kept);
    await deleteAsset(stripped);
    await deleteAsset(reread);
  });

  testWidgets('preserveAnimation rejects animated image transforms', (
    tester,
  ) async {
    final gif = animatedGif();
    final passthrough = await processBytes(
      gif,
      'gif',
      const MediaProcessingOptions(),
    );
    expect(await passthrough.readBytes(), gif);
    await expectLater(
      processBytes(
        gif,
        'gif',
        const MediaProcessingOptions(format: OutputFormat.jpeg),
      ),
      throwsA(
        isA<MediaPickerException>()
            .having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.unsupportedOperation,
            )
            .having((e) => e.operation, 'operation', 'process'),
      ),
    );
    final flattened = await processBytes(
      gif,
      'gif',
      const MediaProcessingOptions(
        format: OutputFormat.jpeg,
        preserveAnimation: false,
      ),
    );
    expect(flattened.width, 1);
    expect(flattened.height, 1);
    await deleteAsset(passthrough);
    await deleteAsset(flattened);
  });

  testWidgets('cache inspection, handles, release and saveAssetStream', (
    tester,
  ) async {
    await clearCache();
    final png = await makePng(64, 32);
    final asset = await processBytes(
      png,
      'png',
      const MediaProcessingOptions(format: OutputFormat.jpeg),
    );
    expect(asset.path, isNotNull);
    final cached = await listCachedAssets();
    expect(cached.any((c) => c.path == asset.path), isTrue);
    final info = await cacheInfo();
    expect(info.fileCount, greaterThanOrEqualTo(1));
    expect(info.totalBytes, greaterThanOrEqualTo(asset.fileSize));

    final handle = asset.toHandle();
    final restored = await openAssetHandle(
      PickedAssetHandle.fromJson(handle.toJson()),
    );
    expect(await restored.readBytes(), await asset.readBytes());

    final dir = await Directory.systemTemp.createTemp('nitro_picker_save_');
    final outPath = '${dir.path}/nested/out.jpg';
    final op = saveAssetStream(asset, path: outPath, chunkSize: 64);
    final progress = <TransferProgress>[];
    final sub = op.progress.listen(progress.add);
    await op.result;
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(File(outPath).existsSync(), isTrue);
    expect(File(outPath).readAsBytesSync(), await asset.readBytes());
    expect(progress.first.completed, 0);
    expect(progress.last.fraction, 1);
    expect(progress.length, greaterThan(2));

    final canceled = PickCancelToken()..cancel();
    await expectLater(
      saveAssetStream(
        asset,
        path: '${dir.path}/canceled.jpg',
        cancelToken: canceled,
      ).result,
      throwsA(
        isA<MediaPickerException>()
            .having((e) => e.code, 'code', MediaPickerErrorCode.canceled)
            .having((e) => e.operation, 'operation', 'saveAsset'),
      ),
    );
    expect(File('${dir.path}/canceled.jpg').existsSync(), isFalse);

    await deleteAsset(asset);
    expect(
      (await listCachedAssets()).any((c) => c.path == asset.path),
      isFalse,
    );
    await expectLater(
      openAssetHandle(handle),
      throwsA(
        isA<MediaPickerException>()
            .having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.processingFailed,
            )
            .having((e) => e.operation, 'operation', 'openHandle'),
      ),
    );
    await restored.release();
    await dir.delete(recursive: true);
  });

  testWidgets('processing operations and structured error operations', (
    tester,
  ) async {
    final png = await makePng(120, 60);
    final op = startProcessBytes(
      png,
      'png',
      const MediaProcessingOptions(maxDimension: 60, format: OutputFormat.jpeg),
    );
    final progress = <TransferProgress>[];
    final sub = op.progress.listen(progress.add);
    final asset = await op.result;
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect([asset.width, asset.height], [60, 30]);
    expect(progress.first.completed, 0);
    expect(progress.last.fraction, 1);
    await asset.release();

    try {
      await processBytes(
        png,
        'png',
        const MediaProcessingOptions(maxDimension: 0),
      );
      fail('expected MediaPickerException');
    } on MediaPickerException catch (e) {
      expect(e.code, MediaPickerErrorCode.invalidOptions);
      expect(e.operation, MediaPickerErrorOperation.process);
    }
    await expectLater(
      readClipboardMedia(),
      throwsA(
        isA<MediaPickerException>()
            .having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.unsupportedOperation,
            )
            .having((e) => e.operation, 'operation', 'clipboard'),
      ),
    );
  });

  testWidgets('gallery layer reports capabilities and unsupported platforms', (
    tester,
  ) async {
    final caps = await MediaPicker.instance.capabilities;
    final supported = Platform.isAndroid || Platform.isIOS;
    expect(caps.supportsGallery, supported);
    expect(caps.supportsAlbums, supported);
    expect(caps.supportsGallerySave, supported);
    expect(caps.supportsGalleryDelete, supported);
    if (supported) {
      expect(caps.supportsLimitedAccess, isTrue);
    } else {
      expect(caps.supportsLimitedAccess, isFalse);
      await expectLater(
        galleryPermission(),
        throwsA(
          isA<MediaPickerException>()
              .having(
                (e) => e.code,
                'code',
                MediaPickerErrorCode.galleryUnavailable,
              )
              .having((e) => e.operation, 'operation', 'gallery'),
        ),
      );
    }
  });

  testWidgets('gallery permission, save, albums, assets, thumbnail and file', (
    tester,
  ) async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    final permission = await galleryPermission(request: true);
    expect(
      permission == GalleryPermission.granted ||
          permission == GalleryPermission.limited,
      isTrue,
      reason: 'grant photo-library permission before running the gallery test',
    );
    final png = await makePng(40, 20);
    final uniqueName =
        'nitro_gallery_${DateTime.now().millisecondsSinceEpoch}.png';
    final savedId = await gallerySave(
      png,
      fileExtension: 'png',
      fileName: uniqueName,
      albumName: 'NitroGalleryTest',
    );
    expect(savedId, isNotEmpty);

    final albums = await galleryAlbums();
    expect(albums, isNotEmpty);
    expect(albums.first.isAll, isTrue);
    expect(albums.first.assetCount, greaterThanOrEqualTo(1));
    expect(albums.first.coverAssetId, isNotNull);
    final testAlbum = albums.firstWhere(
      (album) =>
          album.name == 'NitroGalleryTest' || (album.coverAssetId == savedId),
      orElse: () => throw TestFailure(
        'Expected a NitroGalleryTest album with the saved cover; got '
        '${albums.map((a) => '${a.name}:${a.assetCount}').toList()}',
      ),
    );
    expect(testAlbum.assetCount, greaterThanOrEqualTo(1));
    expect(testAlbum.coverAssetId, isNotNull);

    final page = await galleryAssets(offset: 0, limit: 60);
    final saved = page.where((asset) => asset.id == savedId).toList();
    expect(saved, hasLength(1));
    expect(saved.single.kind, MediaKind.image);
    expect(saved.single.fileName, uniqueName);
    expect(saved.single.width, 40);
    expect(saved.single.height, 20);
    expect(saved.single.createdAt, isNotNull);

    final imagePage = await galleryAssets(
      offset: 0,
      limit: 10,
      kinds: const [MediaKind.image],
    );
    expect(imagePage.every((a) => a.kind == MediaKind.image), isTrue);
    if (testAlbum.id != null) {
      final albumPage = await galleryAssets(
        albumId: testAlbum.id,
        offset: 0,
        limit: 10,
      );
      expect(albumPage.any((a) => a.id == savedId), isTrue);
    }
    expect(await galleryAssets(offset: 100000, limit: 10), isEmpty);

    final thumb = await galleryThumbnail(savedId, maxDimension: 64);
    expect(thumb.path, isNotNull);
    expect(File(thumb.path!).existsSync(), isTrue);
    expect(thumb.width, lessThanOrEqualTo(64));
    expect(thumb.height, lessThanOrEqualTo(64));
    expect(thumb.kind, MediaKind.image);
    final thumbSize = await decodeSize(await thumb.readBytes());
    expect(thumbSize.width, lessThanOrEqualTo(64));
    expect(thumbSize.height, lessThanOrEqualTo(64));
    await thumb.release();

    final full = await galleryFile(
      savedId,
      const MediaProcessingOptions(maxDimension: 32),
    );
    expect(full.path, isNotNull);
    expect(full.width, lessThanOrEqualTo(32));
    expect(full.height, lessThanOrEqualTo(32));
    expect((await full.readBytes()).isNotEmpty, isTrue);
    await full.release();

    await expectLater(
      galleryThumbnail('missing-gallery-asset-id'),
      throwsA(
        isA<MediaPickerException>()
            .having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.galleryAssetNotFound,
            )
            .having((e) => e.operation, 'operation', 'gallery'),
      ),
    );

    if (Platform.isAndroid) {
      final deleted = await galleryDelete([savedId]);
      expect(deleted, [savedId]);
      final after = await galleryAssets(offset: 0, limit: 60);
      expect(after.any((asset) => asset.id == savedId), isFalse);
    }
  });

  testWidgets('pending result is null without a pending pick', (tester) async {
    final sw = Stopwatch()..start();
    expect(
      await getPendingResult(timeout: const Duration(seconds: 30)),
      isNull,
    );
    expect(sw.elapsed, lessThan(const Duration(seconds: 2)));

    final fake = _RecordingPlatform();
    final picker = MediaPicker(platform: fake);
    final result = await picker.capture(
      const CaptureMediaOptions(
        kind: MediaKind.video,
        maxDuration: Duration(seconds: 8),
        processing: MediaProcessingOptions(
          maxWidth: 640,
          maxVideoDuration: Duration(seconds: 6),
        ),
      ),
    );
    expect(result.single!.fileName, 'fake.jpg');
    expect(fake.lastCapture!.maxDuration, const Duration(seconds: 8));
    expect(fake.lastCapture!.processing.maxWidth, 640);
    expect(
      fake.lastCapture!.processing.maxVideoDuration,
      const Duration(seconds: 6),
    );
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
        supportsWebpOutput: false,
        supportsVideoThumbnails: false,
        supportsVideoTrimming: true,
        supportsPendingResult: false,
        supportsExif: false,
        supportsExifWrite: false,
        supportsSaveToGallery: false,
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
  Future<CachePruneResult> pruneCache({
    Duration? maxAge,
    int? maxBytes,
  }) async => const CachePruneResult(removedFiles: 0, freedBytes: 0);

  @override
  Future<bool> saveToGallery(PickedAsset asset) async => false;

  @override
  Future<bool> cancelActivePicker() async => false;

  @override
  Stream<PickProgress> get progress => const Stream<PickProgress>.empty();

  @override
  Future<void> deleteAsset(PickedAsset asset) async {}

  @override
  Future<void> saveAsset(PickedAsset asset, {String? path}) async {}

  @override
  Future<PickedAsset> processFile(
    String path,
    MediaProcessingOptions options,
  ) async => throw UnimplementedError();

  @override
  Future<PickedAsset> processUri(
    String uri,
    MediaProcessingOptions options,
  ) async => throw UnimplementedError();

  @override
  Future<PickedAsset> processBytes(
    Uint8List data,
    String fileExtension,
    MediaProcessingOptions options,
  ) async => throw UnimplementedError();

  @override
  Future<Uint8List> videoThumbnail(
    PickedAsset asset, {
    required int maxDimension,
    required int timeMs,
  }) async => Uint8List(0);
}
