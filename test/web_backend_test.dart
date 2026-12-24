// Browser tests for the web backend (no Flutter engine involved):
//   flutter pub run test -p chrome test/web_backend_test.dart
//   flutter pub run test -p chrome -c dart2wasm test/web_backend_test.dart
@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:nitro_media_picker/nitro_media_picker.dart';
import 'package:nitro_media_picker/src/backend_web.dart';
import 'package:nitro_media_picker/web.dart'
    show PickedAssetWeb, WebBlobMediaSource, WebFileMediaSource, WebMediaPicker;
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

Future<Uint8List> _encodeCanvas(int width, int height, String type) async {
  final canvas = web.OffscreenCanvas(width, height);
  final ctx = canvas.getContext('2d') as web.OffscreenCanvasRenderingContext2D;
  ctx.fillStyle = '#3366CC'.toJS;
  ctx.fillRect(0, 0, width.toDouble(), height.toDouble());
  final blob =
      await canvas
          .convertToBlob(web.ImageEncodeOptions(type: type, quality: 0.9))
          .toDart;
  final buffer = await blob.arrayBuffer().toDart;
  return buffer.toDart.asUint8List();
}

/// Splices an APP1 Exif segment (Make = "NitroTest") into a valid JPEG.
Uint8List _withExifMake(Uint8List jpeg) {
  final make = 'NitroTest'.codeUnits.followedBy([0]).toList();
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
  u32(make.length);
  u32(8 + 2 + 12 + 4); // value offset
  u32(0); // next IFD
  tiff.addAll(make);
  final payload = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00, ...tiff];
  final len = payload.length + 2;
  final app1 = [0xFF, 0xE1, (len >> 8) & 0xFF, len & 0xFF, ...payload];
  // Insert right after SOI (FF D8).
  return Uint8List.fromList([0xFF, 0xD8, ...app1, ...jpeg.skip(2)]);
}

void main() {
  late MediaPickerPlatform platform;

  setUp(() => platform = createPlatform());

  test(
    'createPlatform returns the web backend with honest capabilities',
    () async {
      final caps = await platform.capabilities();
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
      expect(caps.supportsSaveToGallery, isFalse);
      expect(platform.hasPendingPick, isFalse);
      expect(await platform.takePendingResult(Duration.zero), isNull);
    },
  );

  test('processBytes resizes and re-encodes PNG to JPEG in memory', () async {
    final png = await _encodeCanvas(200, 100, 'image/png');
    final asset = await platform.processBytes(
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
    expect((await asset.readBytes()).length, asset.fileSize);
  });

  test(
    'original format with no size limit passes bytes through untouched',
    () async {
      final png = await _encodeCanvas(120, 60, 'image/png');
      final asset = await platform.processBytes(
        png,
        'png',
        const MediaProcessingOptions(),
      );
      expect(asset.mimeType, 'image/png');
      expect(asset.width, 120);
      expect(asset.height, 60);
      expect(asset.fileSize, png.length);
      expect(asset.fileName, 'image.png');
      expect(await asset.readBytes(), png);
    },
  );

  test('resize keeps PNG for original and never upscales', () async {
    final png = await _encodeCanvas(200, 100, 'image/png');
    final small = await platform.processBytes(
      png,
      'png',
      const MediaProcessingOptions(maxWidth: 64),
    );
    expect(small.mimeType, 'image/png');
    expect(small.width, 64);
    expect(small.height, 32);

    final unchanged = await platform.processBytes(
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

  test('maxHeight is respected and never upscales', () async {
    final png = await _encodeCanvas(200, 100, 'image/png');
    final tall = await platform.processBytes(
      png,
      'png',
      const MediaProcessingOptions(maxHeight: 50, format: OutputFormat.png),
    );
    expect(tall.mimeType, 'image/png');
    expect(tall.width, 100);
    expect(tall.height, 50);
  });

  test('includeExif reports dimensions and parses JPEG EXIF tags', () async {
    final png = await _encodeCanvas(40, 30, 'image/png');
    final withExif = await platform.processBytes(
      png,
      'png',
      const MediaProcessingOptions(includeExif: true),
    );
    expect(withExif.exif, isNotNull);
    expect(withExif.exif!.width, 40);
    expect(withExif.exif!.height, 30);
    final withoutExif = await platform.processBytes(
      png,
      'png',
      const MediaProcessingOptions(),
    );
    expect(withoutExif.exif, isNull);

    final jpeg = _withExifMake(await _encodeCanvas(32, 16, 'image/jpeg'));
    final parsed = await platform.processBytes(
      jpeg,
      'jpg',
      const MediaProcessingOptions(includeExif: true),
    );
    expect(parsed.mimeType, 'image/jpeg');
    expect(parsed.width, 32);
    expect(parsed.height, 16);
    expect(parsed.exif!.make, 'NitroTest');
  });

  test('HEIC is rejected instead of silently writing JPEG', () async {
    final png = await _encodeCanvas(16, 16, 'image/png');
    await expectLater(
      platform.processBytes(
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
  });

  test('processFile is unsupported and points at processBytes', () async {
    await expectLater(
      platform.processFile('/tmp/nope.jpg', const MediaProcessingOptions()),
      throwsA(
        isA<MediaPickerException>()
            .having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.unsupportedOperation,
            )
            .having((e) => e.message, 'message', contains('processBytes'))
            .having((e) => e.isUnsupported, 'isUnsupported', isTrue),
      ),
    );
  });

  test('clearCache revokes blob URLs and is idempotent', () async {
    final png = await _encodeCanvas(20, 20, 'image/png');
    final a = await platform.processBytes(
      png,
      'png',
      const MediaProcessingOptions(),
    );
    final b = await platform.processBytes(
      png,
      'png',
      const MediaProcessingOptions(format: OutputFormat.jpeg),
    );
    expect(a.uri, startsWith('blob:'));
    expect(b.uri, startsWith('blob:'));
    final removed = await platform.clearCache();
    expect(removed, greaterThanOrEqualTo(2));
    expect(await platform.clearCache(), 0);
  });

  test('processUri fetches a blob URL through the pipeline', () async {
    final png = await _encodeCanvas(80, 40, 'image/png');
    final blob = web.Blob(
      [png.toJS].toJS,
      web.BlobPropertyBag(type: 'image/png'),
    );
    final url = web.URL.createObjectURL(blob);
    try {
      final asset = await platform.processUri(
        url,
        const MediaProcessingOptions(maxWidth: 40, format: OutputFormat.jpeg),
      );
      expect(asset.mimeType, 'image/jpeg');
      expect(asset.width, 40);
      expect(asset.height, 20);
      expect(asset.path, isNull);
      expect((await asset.readBytes()).length, asset.fileSize);
    } finally {
      web.URL.revokeObjectURL(url);
    }
    await expectLater(
      platform.processUri(
        'https://example.invalid/never.png',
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

  test('webp output is encoded as WebP when the browser supports it', () async {
    final png = await _encodeCanvas(60, 30, 'image/png');
    final asset = await platform.processBytes(
      png,
      'png',
      const MediaProcessingOptions(maxWidth: 30, format: OutputFormat.webp),
    );
    expect(asset.mimeType, 'image/webp');
    expect(asset.width, 30);
    expect(asset.height, 15);
    expect(asset.fileName, endsWith('.webp'));
    final bytes = await asset.readBytes();
    // RIFF....WEBP
    expect(bytes.sublist(0, 4), [0x52, 0x49, 0x46, 0x46]);
    expect(bytes.sublist(8, 12), [0x57, 0x45, 0x42, 0x50]);
  });

  test('deleteAsset revokes one blob URL and is idempotent', () async {
    await platform.clearCache();
    final png = await _encodeCanvas(10, 10, 'image/png');
    final keep = await platform.processBytes(
      png,
      'png',
      const MediaProcessingOptions(),
    );
    final gone = await platform.processBytes(
      png,
      'png',
      const MediaProcessingOptions(format: OutputFormat.jpeg),
    );
    await platform.deleteAsset(gone);
    await platform.deleteAsset(gone);
    expect(await platform.clearCache(), 1);
    expect(keep.uri, startsWith('blob:'));
  });

  test(
    'generateThumbnail returns a JPEG image and cleans up its blob',
    () async {
      await platform.clearCache();
      final png = await _encodeCanvas(200, 100, 'image/png');
      final picker = MediaPicker(platform: WebMediaPickerPlatform());
      // Keep only one source blob, then generate a thumbnail.
      final source2 = await platform.processBytes(
        png,
        'png',
        const MediaProcessingOptions(),
      );
      final thumb = await picker.generateThumbnail(source2, maxDimension: 64);
      expect(thumb.length, greaterThan(0));
      expect(thumb.sublist(0, 2), [0xFF, 0xD8]); // JPEG SOI
      expect(thumb.length, lessThan(source2.fileSize));
      // The temporary thumbnail blob was deleted; only the source remains.
      expect(await platform.clearCache(), 1);
    },
  );

  test('videoThumbnail extracts a frame from a recorded WebM', () async {
    final videoBytes = await _makeWebm();
    final blob = web.Blob(
      [videoBytes.toJS].toJS,
      web.BlobPropertyBag(type: 'video/webm'),
    );
    final url = web.URL.createObjectURL(blob);
    try {
      final asset = PickedAsset(
        path: null,
        uri: url,
        kind: MediaKind.video,
        mimeType: 'video/webm',
        width: 64,
        height: 48,
        fileSize: videoBytes.length,
        fileName: 'clip.webm',
        durationMs: 300,
      );
      final thumb = await platform.videoThumbnail(
        asset,
        maxDimension: 32,
        timeMs: 0,
      );
      expect(thumb.sublist(0, 2), [0xFF, 0xD8]); // JPEG SOI
      // Decode the thumbnail and inspect its pixel size and colour.
      final thumbBlob = web.Blob(
        [thumb.toJS].toJS,
        web.BlobPropertyBag(type: 'image/jpeg'),
      );
      final thumbUrl = web.URL.createObjectURL(thumbBlob);
      try {
        final img =
            web.HTMLImageElement()
              ..src = thumbUrl
              ..decoding = 'async';
        await img.decode().toDart;
        expect(img.naturalWidth, 32);
        expect(img.naturalHeight, 24);
        final canvas = web.OffscreenCanvas(32, 24);
        final ctx =
            canvas.getContext('2d') as web.OffscreenCanvasRenderingContext2D;
        ctx.drawImage(img, 0, 0);
        final pixel = ctx.getImageData(16, 12, 1, 1).data;
        expect(pixel.toDart[0], greaterThan(150)); // red frame (#FF0000)
      } finally {
        web.URL.revokeObjectURL(thumbUrl);
      }
    } finally {
      web.URL.revokeObjectURL(url);
    }
  });

  test(
    'openRead streams Blob slices and readRange reads only the range',
    () async {
      final png = await _encodeCanvas(300, 300, 'image/png');
      final asset = await platform.processBytes(
        png,
        'png',
        const MediaProcessingOptions(),
      );
      final expected = await asset.readBytes();
      final chunks = await asset.openRead(chunkSize: 256).toList();
      expect(chunks.length, greaterThan(1));
      expect(chunks.every((c) => c.length <= 256), isTrue);
      expect(chunks.expand((c) => c), expected);

      final ranged =
          await asset.openRead(start: 10, end: 800, chunkSize: 200).toList();
      expect(ranged.every((c) => c.length <= 200), isTrue);
      expect(ranged.expand((c) => c), expected.sublist(10, 800));
      expect(await asset.readRange(10, 800), expected.sublist(10, 800));
      expect(await asset.readRange(0, 64), expected.sublist(0, 64));
      expect(await asset.readRange(64, 64), isEmpty);
      expect(await asset.readRange(expected.length), isEmpty);
      expect(
        () => asset.openRead(chunkSize: 0),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.invalidOptions,
          ),
        ),
      );
      await expectLater(
        asset.readRange(0, expected.length + 1),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.invalidOptions,
          ),
        ),
      );
    },
  );

  test('web asset exposes the original File and Blob', () async {
    final png = await _encodeCanvas(32, 32, 'image/png');
    final asset = await platform.processBytes(
      png,
      'png',
      const MediaProcessingOptions(),
    );
    expect(asset.webBlob, isA<web.Blob>());
    expect(asset.webFile, isA<web.File>());
    expect(asset.blob, isA<web.Blob>());
    expect(asset.file, isA<web.File>());
    expect(asset.file!.name, 'image.png');
    expect(asset.file!.size, asset.fileSize);
    expect(asset.blob!.type, 'image/png');

    final resized = await platform.processBytes(
      png,
      'png',
      const MediaProcessingOptions(maxWidth: 16, format: OutputFormat.jpeg),
    );
    expect(resized.blob, isA<web.Blob>());
    expect(resized.blob!.type, 'image/jpeg');
    expect(resized.file, isNull);
    expect(resized.webFile, isNull);
    expect(resized.blob!.size, resized.fileSize);
  });

  test(
    'Web File and Blob sources feed the pipeline without byte copies',
    () async {
      final png = await _encodeCanvas(96, 48, 'image/png');
      final file = web.File(
        [png.toJS].toJS,
        'custom-input.png',
        web.FilePropertyBag(type: 'image/png'),
      );
      final picker = MediaPicker(platform: platform);

      final fromFile = await picker.processWebFile(file);
      expect(fromFile.mimeType, 'image/png');
      expect(fromFile.blob, isA<web.Blob>());
      expect(fromFile.file, isA<web.File>());
      expect(fromFile.file!.name, 'custom-input.png');
      expect(await fromFile.readBytes(), png);
      expect(fromFile.blob!.size, png.length);

      final imported = await picker.importMedia(WebFileMediaSource(file));
      expect(imported.file!.name, 'custom-input.png');
      expect(imported.file!.size, png.length);

      final blob = web.Blob(
        [png.toJS].toJS,
        web.BlobPropertyBag(type: 'image/png'),
      );
      final fromBlob = await picker.processWebBlob(
        blob,
        fileName: 'recorded.png',
        kind: MediaKind.image,
      );
      expect(fromBlob.fileName, 'recorded.png');
      expect(fromBlob.file, isNull);
      expect(fromBlob.blob, isA<web.Blob>());
      expect(await fromBlob.readBytes(), png);

      final fromBlobImported = await picker.importMedia(
        WebBlobMediaSource(blob, fileName: 'pasted.png'),
      );
      expect(fromBlobImported.fileName, 'pasted.png');
      expect(fromBlobImported.file, isNull);

      final encoded = await picker.processWebFile(
        file,
        const MediaProcessingOptions(format: OutputFormat.jpeg),
      );
      expect(encoded.mimeType, 'image/jpeg');
      expect(encoded.file, isNull);
      expect(encoded.blob, isA<web.Blob>());
      expect(encoded.blob!.type, 'image/jpeg');
    },
  );

  test('pruneCache enforces maxAge and maxBytes on tracked blobs', () async {
    await platform.clearCache();
    final png = await _encodeCanvas(50, 50, 'image/png');
    final a = await platform.processBytes(
      png,
      'png',
      const MediaProcessingOptions(format: OutputFormat.jpeg),
    );
    await Future<void>.delayed(const Duration(milliseconds: 25));
    final b = await platform.processBytes(
      png,
      'png',
      const MediaProcessingOptions(format: OutputFormat.jpeg),
    );
    expect(b.fileSize, greaterThan(0));
    // Only the older blob is expired.
    final byAge = await platform.pruneCache(
      maxAge: const Duration(milliseconds: 12),
    );
    expect(byAge.removedFiles, 1);
    expect(byAge.freedBytes, a.fileSize);
    expect(await platform.clearCache(), 1);

    // Size cap: create two assets and keep only the newest within the cap.
    await platform.clearCache();
    final fresh = await platform.processBytes(
      png,
      'png',
      const MediaProcessingOptions(format: OutputFormat.jpeg),
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final newer = await platform.processBytes(
      png,
      'png',
      const MediaProcessingOptions(format: OutputFormat.jpeg),
    );
    final bySize = await platform.pruneCache(maxBytes: newer.fileSize);
    expect(bySize.removedFiles, 1);
    expect(bySize.freedBytes, fresh.fileSize);
    expect(await platform.clearCache(), 1);

    // maxBytes: 0 removes everything and reports freed bytes.
    final all = await platform.processBytes(
      png,
      'png',
      const MediaProcessingOptions(format: OutputFormat.jpeg),
    );
    final empty = await platform.pruneCache(maxBytes: 0);
    expect(empty.removedFiles, 1);
    expect(empty.freedBytes, all.fileSize);
    expect(await platform.clearCache(), 0);
  });

  test('web rejects saveToGallery and cannot cancel the file dialog', () async {
    final png = await _encodeCanvas(10, 10, 'image/png');
    final asset = await platform.processBytes(
      png,
      'png',
      const MediaProcessingOptions(),
    );
    await expectLater(
      platform.saveToGallery(asset),
      throwsA(
        isA<MediaPickerException>().having(
          (e) => e.code,
          'code',
          MediaPickerErrorCode.unsupportedOperation,
        ),
      ),
    );
    expect(await platform.cancelActivePicker(), isFalse);
    await platform.deleteAsset(asset);
  });

  test('MediaPicker pruneCache validates through the web facade', () async {
    final picker = MediaPicker(platform: WebMediaPickerPlatform());
    await expectLater(
      picker.pruneCache(),
      throwsA(
        isA<MediaPickerException>().having(
          (e) => e.code,
          'code',
          MediaPickerErrorCode.invalidOptions,
        ),
      ),
    );
    await expectLater(
      picker.pruneCache(maxBytes: -5),
      throwsA(
        isA<MediaPickerException>().having(
          (e) => e.code,
          'code',
          MediaPickerErrorCode.invalidOptions,
        ),
      ),
    );
    final result = await picker.pruneCache(maxBytes: 0);
    expect(result.removedFiles, greaterThanOrEqualTo(0));
    expect(result.freedBytes, greaterThanOrEqualTo(0));
  });

  test(
    'MediaPicker facade gates HEIC, validates and caches capabilities',
    () async {
      final picker = MediaPicker(platform: WebMediaPickerPlatform());
      final caps = await picker.capabilities;
      expect(caps.platform, 'web');
      expect(await picker.capabilities, same(caps));
      await expectLater(
        picker.processBytes(
          Uint8List(1),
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
        picker.pick(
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
      await expectLater(
        picker.pick(const PickMediaOptions(selectionLimit: 0)),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.invalidOptions,
          ),
        ),
      );
      expect(await picker.getPendingResult(), isNull);
    },
  );
}

Future<Uint8List> _makeWebm() async {
  final canvas =
      web.HTMLCanvasElement()
        ..width = 64
        ..height = 48;
  canvas.style.display = 'none';
  web.document.body?.appendChild(canvas);
  final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D;
  ctx.fillStyle = '#FF0000'.toJS;
  ctx.fillRect(0, 0, 64, 48);
  final stream = canvas.captureStream(10);
  final mime =
      web.MediaRecorder.isTypeSupported('video/webm;codecs=vp8')
          ? 'video/webm;codecs=vp8'
          : 'video/webm';
  final recorder = web.MediaRecorder(
    stream,
    web.MediaRecorderOptions(mimeType: mime),
  );
  final chunks = <web.Blob>[];
  final done = Completer<void>();
  recorder.addEventListener(
    'dataavailable',
    ((web.BlobEvent e) {
      if (e.data.size > 0) chunks.add(e.data);
    }).toJS,
  );
  recorder.addEventListener(
    'stop',
    ((web.Event _) {
      if (!done.isCompleted) done.complete();
    }).toJS,
  );
  recorder.start();
  await Future<void>.delayed(const Duration(milliseconds: 350));
  recorder.stop();
  await done.future.timeout(const Duration(seconds: 10));
  canvas.remove();
  final blob = web.Blob(chunks.toJS, web.BlobPropertyBag(type: 'video/webm'));
  final buffer = await blob.arrayBuffer().toDart;
  return buffer.toDart.asUint8List();
}
