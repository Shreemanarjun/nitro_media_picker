import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nitro_media_picker/nitro_media_picker.dart';

const _caps = MediaPickerCapabilities(
  platform: 'test',
  canPick: true,
  canCapture: true,
  supportsVideo: true,
  supportsMultiSelect: true,
  supportsOrderedSelection: false,
  supportsHeicOutput: false,
  supportsPendingResult: true,
  supportsExif: true,
);

class _FakePlatform implements MediaPickerPlatform {
  _FakePlatform({this.caps = _caps});

  MediaPickerCapabilities caps;
  int capabilityCalls = 0;
  PickMediaOptions? lastPick;
  CaptureMediaOptions? lastCapture;
  ImageProcessingOptions? lastProcessing;
  bool pending = false;
  Future<PickResult?> Function(Duration)? onTakePending;
  Future<PickResult> Function(PickMediaOptions)? onPick;
  Future<PickResult> Function(CaptureMediaOptions)? onCapture;
  int cacheClears = 0;

  @override
  Future<MediaPickerCapabilities> capabilities() async {
    capabilityCalls += 1;
    return caps;
  }

  @override
  Future<PickResult> pickMedia(PickMediaOptions options) async {
    lastPick = options;
    return onPick == null
        ? PickResult.picked([_asset('a.jpg')])
        : onPick!(options);
  }

  @override
  Future<PickResult> captureMedia(CaptureMediaOptions options) async {
    lastCapture = options;
    return onCapture == null
        ? PickResult.picked([_asset('c.jpg')])
        : onCapture!(options);
  }

  @override
  bool get hasPendingPick => pending;

  @override
  Future<PickResult?> takePendingResult(Duration timeout) async =>
      onTakePending == null ? null : onTakePending!(timeout);

  @override
  Future<int> clearCache() async {
    cacheClears += 1;
    return 3;
  }

  @override
  Future<PickedAsset> processFile(
          String path, ImageProcessingOptions options) async =>
      _asset(path);

  @override
  Future<PickedAsset> processBytes(
      Uint8List data, String ext, ImageProcessingOptions options) async {
    lastProcessing = options;
    return _asset('bytes.$ext');
  }
}

PickedAsset _asset(String name) => PickedAsset(
      path: '/tmp/$name',
      uri: 'file:///tmp/$name',
      kind: MediaKind.image,
      mimeType: 'image/jpeg',
      width: 100,
      height: 50,
      fileSize: 1234,
      fileName: name,
      durationMs: 0,
      readBytes: () async => Uint8List.fromList([1, 2, 3]),
    );

void main() {
  group('validatePickOptions', () {
    test('accepts and normalises defaults', () {
      final o = validatePickOptions(const PickMediaOptions());
      expect(o.mediaKinds, [MediaKind.image]);
      expect(o.selectionLimit, 1);
      expect(o.orderedSelection, isFalse);
      expect(o.processing, ImageProcessingOptions.none);
      expect(o.processing.maxWidth, isNull);
      expect(o.processing.maxHeight, isNull);
      expect(o.processing.quality, 0.85);
      expect(o.processing.format, OutputFormat.original);
      expect(o.processing.includeExif, isFalse);
      expect(o.allowsImages, isTrue);
      expect(o.allowsVideos, isFalse);
    });

    test('deduplicates media kinds while keeping order', () {
      final o = validatePickOptions(const PickMediaOptions(
        mediaKinds: [
          MediaKind.video,
          MediaKind.image,
          MediaKind.video,
          MediaKind.image,
        ],
        selectionLimit: null,
        orderedSelection: true,
        processing: ImageProcessingOptions(
          maxWidth: 1920,
          maxHeight: 1080,
          quality: 0.5,
          format: OutputFormat.png,
          includeExif: true,
        ),
      ));
      expect(o.mediaKinds, [MediaKind.video, MediaKind.image]);
      expect(o.allowsImages, isTrue);
      expect(o.allowsVideos, isTrue);
      expect(o.selectionLimit, isNull);
      expect(o.orderedSelection, isTrue);
      expect(o.processing.maxWidth, 1920);
      expect(o.processing.maxHeight, 1080);
      expect(o.processing.quality, 0.5);
      expect(o.processing.format, OutputFormat.png);
      expect(o.processing.includeExif, isTrue);
    });

    test('rejects out-of-range values with E_INVALID_OPTIONS', () {
      const badProcessing = <ImageProcessingOptions>[
        ImageProcessingOptions(quality: -0.01),
        ImageProcessingOptions(quality: 1.01),
        ImageProcessingOptions(quality: double.nan),
        ImageProcessingOptions(quality: double.infinity),
        ImageProcessingOptions(maxWidth: 0),
        ImageProcessingOptions(maxHeight: -5),
      ];
      final invalid = <PickMediaOptions>[
        const PickMediaOptions(mediaKinds: []),
        const PickMediaOptions(selectionLimit: 0),
        const PickMediaOptions(selectionLimit: -1),
        for (final p in badProcessing) PickMediaOptions(processing: p),
      ];
      for (final options in invalid) {
        expect(
          () => validatePickOptions(options),
          throwsA(isA<MediaPickerException>().having(
              (e) => e.code, 'code', MediaPickerErrorCode.invalidOptions)),
          reason: '$options',
        );
      }
    });

    test('accepts boundary values', () {
      expect(
        validatePickOptions(const PickMediaOptions(
          selectionLimit: 1,
          processing: ImageProcessingOptions(quality: 0, maxWidth: 1),
        )),
        isA<PickMediaOptions>(),
      );
      expect(
        validatePickOptions(const PickMediaOptions(
          selectionLimit: null,
          processing: ImageProcessingOptions(quality: 1),
        )).selectionLimit,
        isNull,
      );
    });
  });

  group('validateCaptureOptions', () {
    test('accepts defaults', () {
      final o = validateCaptureOptions(const CaptureMediaOptions());
      expect(o.kind, MediaKind.image);
      expect(o.camera, CameraDevice.back);
      expect(o.maxDuration, isNull);
      expect(o.processing, ImageProcessingOptions.none);
    });

    test('rejects invalid values', () {
      final invalid = <CaptureMediaOptions>[
        const CaptureMediaOptions(maxDuration: Duration.zero),
        const CaptureMediaOptions(maxDuration: Duration(seconds: -1)),
        const CaptureMediaOptions(
            processing: ImageProcessingOptions(maxWidth: 0)),
        const CaptureMediaOptions(
            processing: ImageProcessingOptions(maxHeight: -1)),
        const CaptureMediaOptions(
            processing: ImageProcessingOptions(quality: -1)),
        const CaptureMediaOptions(processing: ImageProcessingOptions(quality: 2)),
        const CaptureMediaOptions(
            processing: ImageProcessingOptions(quality: double.nan)),
      ];
      for (final options in invalid) {
        expect(
          () => validateCaptureOptions(options),
          throwsA(isA<MediaPickerException>().having(
              (e) => e.code, 'code', MediaPickerErrorCode.invalidOptions)),
          reason: '$options',
        );
      }
    });

    test('accepts a positive maxDuration', () {
      final o = validateCaptureOptions(
          const CaptureMediaOptions(maxDuration: Duration(seconds: 15)));
      expect(o.maxDuration, const Duration(seconds: 15));
    });
  });

  group('value objects', () {
    test('copyWith can set and clear nullable fields', () {
      const base = ImageProcessingOptions(maxWidth: 100, maxHeight: 200);
      final widened = base.copyWith(maxWidth: 300);
      expect(widened.maxWidth, 300);
      expect(widened.maxHeight, 200);
      final cleared = widened.copyWith(maxWidth: null);
      expect(cleared.maxWidth, isNull);
      expect(cleared.maxHeight, 200);
      expect(cleared.resizes, isTrue);
      expect(const ImageProcessingOptions().resizes, isFalse);
      expect(const ImageProcessingOptions().isPassthrough, isTrue);
      expect(
        const ImageProcessingOptions(maxWidth: 10).isPassthrough,
        isFalse,
      );
      expect(
        const ImageProcessingOptions(format: OutputFormat.jpeg).isPassthrough,
        isFalse,
      );
    });

    test('options implement ==, hashCode and toString', () {
      const a = PickMediaOptions(
        mediaKinds: [MediaKind.image, MediaKind.video],
        selectionLimit: null,
        processing: ImageProcessingOptions(maxWidth: 10, quality: 0.5),
      );
      final b = const PickMediaOptions(
        mediaKinds: [MediaKind.image, MediaKind.video],
        selectionLimit: null,
        processing: ImageProcessingOptions(maxWidth: 10, quality: 0.5),
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a.toString(), contains('video'));
      expect(a.copyWith(selectionLimit: 4).selectionLimit, 4);
      expect(a.copyWith(processing: null).processing, a.processing);

      const c = CaptureMediaOptions(
        kind: MediaKind.video,
        maxDuration: Duration(seconds: 5),
        processing: ImageProcessingOptions(format: OutputFormat.heic),
      );
      expect(c, c.copyWith());
      expect(c.hashCode, c.copyWith().hashCode);
      expect(c.toString(), contains('Duration'));
      expect(c.copyWith(maxDuration: null).maxDuration, isNull);
      expect(c.copyWith(camera: CameraDevice.front).camera, CameraDevice.front);

      const capsA = _caps;
      const capsB = MediaPickerCapabilities(
        platform: 'test',
        canPick: true,
        canCapture: true,
        supportsVideo: true,
        supportsMultiSelect: true,
        supportsOrderedSelection: false,
        supportsHeicOutput: false,
        supportsPendingResult: true,
        supportsExif: true,
      );
      expect(capsA, capsB);
      expect(capsA.hashCode, capsB.hashCode);
      expect(capsA.toString(), contains('platform: test'));
      expect(capsA == MediaPickerCapabilities.none, isFalse);
    });
  });

  group('PickedAsset & PickResult', () {
    test('models cancellation and picks', () async {
      const canceled = PickResult.canceled();
      expect(canceled.canceled, isTrue);
      expect(canceled.assets, isEmpty);
      expect(canceled.hasResult, isFalse);
      expect(canceled.single, isNull);

      final asset = _asset('a.jpg');
      expect(asset.isInMemory, isFalse);
      expect(await asset.readBytes(), [1, 2, 3]);
      expect(asset.duration, Duration.zero);

      final picked = PickResult.picked([asset]);
      expect(picked.canceled, isFalse);
      expect(picked.hasResult, isTrue);
      expect(picked.assets.single, same(asset));
      expect(picked.single, same(asset));
      expect(picked.toString(), contains('a.jpg'));
      expect(
        () => picked.assets.add(asset),
        throwsUnsupportedError,
      );
    });

    test('web-style asset has no path and reports in-memory', () async {
      final webAsset = PickedAsset(
        uri: 'blob:https://example.com/1',
        kind: MediaKind.image,
        mimeType: 'image/png',
        width: 1,
        height: 1,
        fileSize: 2,
        fileName: 'x.png',
        readBytes: () async => Uint8List(0),
      );
      expect(webAsset.path, isNull);
      expect(webAsset.isInMemory, isTrue);
      expect(await webAsset.readBytes(), isEmpty);

      final noReader = PickedAsset(
        uri: 'blob:x',
        kind: MediaKind.image,
        mimeType: 'image/png',
        width: 1,
        height: 1,
        fileSize: 2,
        fileName: 'x.png',
      );
      await expectLater(
        noReader.readBytes(),
        throwsA(isA<MediaPickerException>().having(
            (e) => e.code, 'code', MediaPickerErrorCode.unsupportedOperation)),
      );
    });

    test('asset duration, optional metadata and enum parsing', () {
      final video = PickedAsset(
        path: '/tmp/v.mp4',
        uri: 'file:///tmp/v.mp4',
        kind: MediaKind.video,
        mimeType: 'video/mp4',
        width: 1920,
        height: 1080,
        fileSize: 999,
        fileName: 'v.mp4',
        durationMs: 3500,
        assetId: 'abc',
        exif: const {'Make': 'Test'},
      );
      expect(video.duration, const Duration(milliseconds: 3500));
      expect(video.assetId, 'abc');
      expect(video.exif, const {'Make': 'Test'});
      expect(video, video);
      expect(video.hashCode, video.hashCode);
      expect(MediaKind.parse('video'), MediaKind.video);
      expect(MediaKind.parse('anything'), MediaKind.image);
      expect(OutputFormat.parse('png'), OutputFormat.png);
      expect(OutputFormat.parse('bogus'), OutputFormat.original);
      expect(CameraDevice.parse('front'), CameraDevice.front);
      expect(CameraDevice.parse('other'), CameraDevice.back);
    });

    test('MediaPickerException formats its code and classifies unsupported', () {
      const e = MediaPickerException(MediaPickerErrorCode.busy, 'busy now');
      expect(e.toString(), contains('E_BUSY'));
      expect(e.toString(), contains('busy now'));
      expect(e.isUnsupported, isFalse);
      expect(
        const MediaPickerException(MediaPickerErrorCode.unsupportedFormat, 'x')
            .isUnsupported,
        isTrue,
      );
      expect(
        const MediaPickerException(MediaPickerErrorCode.notImplemented, 'x')
            .isUnsupported,
        isTrue,
      );
      expect(
        const MediaPickerException(MediaPickerErrorCode.cameraUnavailable, 'x')
            .isUnsupported,
        isTrue,
      );
    });
  });

  group('MediaPicker facade', () {
    test('caches capabilities and passes validated options through', () async {
      final fake = _FakePlatform();
      final picker = MediaPicker(platform: fake);
      expect((await picker.capabilities).platform, 'test');
      expect((await picker.capabilities).canPick, isTrue);
      expect(fake.capabilityCalls, 1);

      final result = await picker.pick(const PickMediaOptions(
        mediaKinds: [MediaKind.image, MediaKind.image, MediaKind.video],
        selectionLimit: null,
        processing: ImageProcessingOptions(maxWidth: 64),
      ));
      expect(result.assets.single.fileName, 'a.jpg');
      expect(fake.lastPick!.mediaKinds, [MediaKind.image, MediaKind.video]);
      expect(fake.lastPick!.selectionLimit, isNull);
      expect(fake.lastPick!.processing.maxWidth, 64);

      await picker.capture(const CaptureMediaOptions(
        kind: MediaKind.video,
        maxDuration: Duration(seconds: 9),
      ));
      expect(fake.lastCapture!.kind, MediaKind.video);
      expect(fake.lastCapture!.maxDuration, const Duration(seconds: 9));
    });

    test('rejects HEIC where the platform cannot encode it', () async {
      final fake = _FakePlatform();
      final picker = MediaPicker(platform: fake);
      await expectLater(
        picker.pick(const PickMediaOptions(
          processing: ImageProcessingOptions(format: OutputFormat.heic),
        )),
        throwsA(isA<MediaPickerException>()
            .having((e) => e.code, 'code',
                MediaPickerErrorCode.unsupportedFormat)
            .having((e) => e.message, 'message', contains('test'))),
      );
      await expectLater(
        picker.capture(const CaptureMediaOptions(
          processing: ImageProcessingOptions(format: OutputFormat.heic),
        )),
        throwsA(isA<MediaPickerException>()
            .having((e) => e.code, 'code',
                MediaPickerErrorCode.unsupportedFormat)),
      );
      expect(fake.lastPick, isNull);
      expect(fake.lastCapture, isNull);

      fake.caps = const MediaPickerCapabilities(
        platform: 'test',
        canPick: true,
        canCapture: true,
        supportsVideo: true,
        supportsMultiSelect: true,
        supportsOrderedSelection: false,
        supportsHeicOutput: true,
        supportsPendingResult: true,
        supportsExif: true,
      );
      final picker2 = MediaPicker(platform: fake);
      await picker2.pick(const PickMediaOptions(
        processing: ImageProcessingOptions(format: OutputFormat.heic),
      ));
      expect(fake.lastPick!.processing.format, OutputFormat.heic);
    });

    test('rejects pick and capture the platform cannot do', () async {
      final fake = _FakePlatform(caps: MediaPickerCapabilities.none);
      final picker = MediaPicker(platform: fake);
      await expectLater(
        picker.pick(),
        throwsA(isA<MediaPickerException>()
            .having((e) => e.code, 'code',
                MediaPickerErrorCode.unsupportedOperation)
            .having((e) => e.isUnsupported, 'isUnsupported', isTrue)),
      );
      await expectLater(
        picker.capture(),
        throwsA(isA<MediaPickerException>()
            .having((e) => e.code, 'code',
                MediaPickerErrorCode.unsupportedOperation)),
      );
      await expectLater(
        picker.getPendingResult(),
        completion(isNull),
      );
      expect(fake.lastPick, isNull);
      expect(fake.lastCapture, isNull);
    });

    test('getPendingResult distinguishes none, canceled, picked and pending',
        () async {
      final fake = _FakePlatform();
      final picker = MediaPicker(platform: fake);

      // nothing pending
      expect(await picker.getPendingResult(), isNull);

      // pending but the request is still open after the timeout
      fake.pending = true;
      fake.onTakePending = (_) async => null;
      final timeout = const Duration(milliseconds: 5);
      expect(await picker.getPendingResult(timeout: timeout), isNull);

      // canceled
      fake.onTakePending = (_) async => const PickResult.canceled();
      expect(await picker.getPendingResult(), isA<PickResult>());
      expect((await picker.getPendingResult())!.canceled, isTrue);

      // picked
      fake.onTakePending = (_) async => PickResult.picked([_asset('p.jpg')]);
      final picked = await picker.getPendingResult();
      expect(picked!.single!.fileName, 'p.jpg');
    });

    test('getPendingResult is a no-op where unsupported', () async {
      final fake = _FakePlatform(
        caps: const MediaPickerCapabilities(
          platform: 'test',
          canPick: true,
          canCapture: true,
          supportsVideo: true,
          supportsMultiSelect: true,
          supportsOrderedSelection: false,
          supportsHeicOutput: false,
          supportsPendingResult: false,
          supportsExif: false,
        ),
      );
      final picker = MediaPicker(platform: fake);
      expect(await picker.getPendingResult(), isNull);
    });

    test('processBytes validates before touching the backend', () async {
      final fake = _FakePlatform();
      final picker = MediaPicker(platform: fake);
      await expectLater(
        picker.processBytes(
          Uint8List(0),
          'png',
          const ImageProcessingOptions(quality: 2),
        ),
        throwsA(isA<MediaPickerException>().having(
            (e) => e.code, 'code', MediaPickerErrorCode.invalidOptions)),
      );
      expect(fake.lastProcessing, isNull);

      final asset = await picker.processBytes(
        Uint8List(4),
        'jpg',
        const ImageProcessingOptions(maxWidth: 32),
      );
      expect(asset.fileName, 'bytes.jpg');
      expect(fake.lastProcessing!.maxWidth, 32);

      await expectLater(
        picker.processBytes(
          Uint8List(1),
          'png',
          const ImageProcessingOptions(format: OutputFormat.heic),
        ),
        throwsA(isA<MediaPickerException>().having((e) => e.code, 'code',
            MediaPickerErrorCode.unsupportedFormat)),
      );
      await expectLater(
        picker.processFile(
          '/tmp/x.png',
          const ImageProcessingOptions(format: OutputFormat.heic),
        ),
        throwsA(isA<MediaPickerException>().having((e) => e.code, 'code',
            MediaPickerErrorCode.unsupportedFormat)),
      );
    });

    test('clearCache and debugSetPlatform', () async {
      final fake = _FakePlatform();
      final picker = MediaPicker(platform: fake);
      expect(await picker.clearCache(), 3);
      expect(fake.cacheClears, 1);

      final other = _FakePlatform();
      picker.debugSetPlatform(other);
      expect(picker.platform, same(other));
      picker.debugSetPlatform(null);
      expect(picker.platform, isA<MediaPickerPlatform>());
    });

    test('top-level functions route through the default instance', () async {
      final fake = _FakePlatform();
      debugSetMediaPickerPlatform(fake);
      addTearDown(() => debugSetMediaPickerPlatform(null));
      expect((await mediaPickerCapabilities).platform, 'test');
      expect((await pickMedia()).assets.single.fileName, 'a.jpg');
      expect((await captureMedia()).assets.single.fileName, 'c.jpg');
      expect(await clearCache(), 3);
      expect(await getPendingResult(), isNull);
      expect((await processBytes(Uint8List(1), 'png')).fileName, 'bytes.png');
      expect((await processFile('/tmp/x.jpg')).fileName, '/tmp/x.jpg');
    });
  });
}
