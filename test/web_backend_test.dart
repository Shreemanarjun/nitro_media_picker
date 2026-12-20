// Browser tests for the web backend (no Flutter engine involved):
//   flutter pub run test -p chrome test/web_backend_test.dart
//   flutter pub run test -p chrome -c dart2wasm test/web_backend_test.dart
@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:nitro_media_picker/nitro_media_picker.dart';
import 'package:nitro_media_picker/src/backend_web.dart';
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

Future<Uint8List> _encodeCanvas(int width, int height, String type) async {
  final canvas = web.OffscreenCanvas(width, height);
  final ctx =
      canvas.getContext('2d') as web.OffscreenCanvasRenderingContext2D;
  ctx.fillStyle = '#3366CC'.toJS;
  ctx.fillRect(0, 0, width.toDouble(), height.toDouble());
  final blob = await canvas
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
  void u32(int v) => tiff.addAll(
      [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);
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

  test('createPlatform returns the web backend with honest capabilities',
      () async {
    final caps = await platform.capabilities();
    expect(caps.platform, 'web');
    expect(caps.canPick, isTrue);
    expect(caps.canCapture, isTrue);
    expect(caps.supportsVideo, isTrue);
    expect(caps.supportsMultiSelect, isTrue);
    expect(caps.supportsOrderedSelection, isFalse);
    expect(caps.supportsHeicOutput, isFalse);
    expect(caps.supportsPendingResult, isFalse);
    expect(caps.supportsExif, isTrue);
    expect(platform.hasPendingPick, isFalse);
    expect(await platform.takePendingResult(Duration.zero), isNull);
  });

  test('processBytes resizes and re-encodes PNG to JPEG in memory', () async {
    final png = await _encodeCanvas(200, 100, 'image/png');
    final asset = await platform.processBytes(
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
    expect((await asset.readBytes()).length, asset.fileSize);
  });

  test('original format with no size limit passes bytes through untouched',
      () async {
    final png = await _encodeCanvas(120, 60, 'image/png');
    final asset = await platform.processBytes(
        png, 'png', const ImageProcessingOptions());
    expect(asset.mimeType, 'image/png');
    expect(asset.width, 120);
    expect(asset.height, 60);
    expect(asset.fileSize, png.length);
    expect(asset.fileName, 'image.png');
    expect(await asset.readBytes(), png);
  });

  test('resize keeps PNG for original and never upscales', () async {
    final png = await _encodeCanvas(200, 100, 'image/png');
    final small = await platform.processBytes(
      png,
      'png',
      const ImageProcessingOptions(maxWidth: 64),
    );
    expect(small.mimeType, 'image/png');
    expect(small.width, 64);
    expect(small.height, 32);

    final unchanged = await platform.processBytes(
      png,
      'png',
      const ImageProcessingOptions(
          maxWidth: 1000, maxHeight: 1000, format: OutputFormat.jpeg),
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
      const ImageProcessingOptions(maxHeight: 50, format: OutputFormat.png),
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
      const ImageProcessingOptions(includeExif: true),
    );
    expect(withExif.exif, isNotNull);
    expect(withExif.exif!['ImageWidth'], 40);
    expect(withExif.exif!['ImageHeight'], 30);
    final withoutExif = await platform.processBytes(
        png, 'png', const ImageProcessingOptions());
    expect(withoutExif.exif, isNull);

    final jpeg = _withExifMake(await _encodeCanvas(32, 16, 'image/jpeg'));
    final parsed = await platform.processBytes(
      jpeg,
      'jpg',
      const ImageProcessingOptions(includeExif: true),
    );
    expect(parsed.mimeType, 'image/jpeg');
    expect(parsed.width, 32);
    expect(parsed.height, 16);
    expect(parsed.exif!['Make'], 'NitroTest');
  });

  test('HEIC is rejected instead of silently writing JPEG', () async {
    final png = await _encodeCanvas(16, 16, 'image/png');
    await expectLater(
      platform.processBytes(
        png,
        'png',
        const ImageProcessingOptions(format: OutputFormat.heic),
      ),
      throwsA(isA<MediaPickerException>().having(
          (e) => e.code, 'code', MediaPickerErrorCode.unsupportedFormat)),
    );
  });

  test('processFile is unsupported and points at processBytes', () async {
    await expectLater(
      platform.processFile('/tmp/nope.jpg', const ImageProcessingOptions()),
      throwsA(isA<MediaPickerException>()
          .having((e) => e.code, 'code',
              MediaPickerErrorCode.unsupportedOperation)
          .having((e) => e.message, 'message', contains('processBytes'))
          .having((e) => e.isUnsupported, 'isUnsupported', isTrue)),
    );
  });

  test('clearCache revokes blob URLs and is idempotent', () async {
    final png = await _encodeCanvas(20, 20, 'image/png');
    final a = await platform
        .processBytes(png, 'png', const ImageProcessingOptions());
    final b = await platform.processBytes(
        png, 'png', const ImageProcessingOptions(format: OutputFormat.jpeg));
    expect(a.uri, startsWith('blob:'));
    expect(b.uri, startsWith('blob:'));
    final removed = await platform.clearCache();
    expect(removed, greaterThanOrEqualTo(2));
    expect(await platform.clearCache(), 0);
  });

  test('MediaPicker facade gates HEIC, validates and caches capabilities',
      () async {
    final picker = MediaPicker(platform: WebMediaPickerPlatform());
    final caps = await picker.capabilities;
    expect(caps.platform, 'web');
    expect(await picker.capabilities, same(caps));
    await expectLater(
      picker.processBytes(
        Uint8List(1),
        'png',
        const ImageProcessingOptions(format: OutputFormat.heic),
      ),
      throwsA(isA<MediaPickerException>().having(
          (e) => e.code, 'code', MediaPickerErrorCode.unsupportedFormat)),
    );
    await expectLater(
      picker.pick(const PickMediaOptions(
          processing: ImageProcessingOptions(format: OutputFormat.heic))),
      throwsA(isA<MediaPickerException>().having(
          (e) => e.code, 'code', MediaPickerErrorCode.unsupportedFormat)),
    );
    await expectLater(
      picker.pick(const PickMediaOptions(selectionLimit: 0)),
      throwsA(isA<MediaPickerException>().having(
          (e) => e.code, 'code', MediaPickerErrorCode.invalidOptions)),
    );
    expect(await picker.getPendingResult(), isNull);
  });
}
