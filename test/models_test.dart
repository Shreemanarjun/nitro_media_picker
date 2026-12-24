import 'dart:async';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:nitro_media_picker/nitro_media_picker.dart';
import 'package:nitro_media_picker/testing.dart';

const _allCaps = MediaPickerCapabilities(
  platform: 'test',
  canPick: true,
  canCapture: true,
  supportsVideo: true,
  supportsMultiSelect: true,
  supportsOrderedSelection: true,
  supportsHeicOutput: true,
  supportsWebpOutput: true,
  supportsVideoThumbnails: true,
  supportsVideoTrimming: true,
  supportsPendingResult: true,
  supportsExif: true,
  supportsExifWrite: true,
  supportsSaveToGallery: true,
);

MediaPickerCapabilities _caps({
  bool canPick = true,
  bool canCapture = true,
  bool supportsVideo = true,
  bool supportsHeicOutput = false,
  bool supportsWebpOutput = false,
  bool supportsVideoThumbnails = false,
  bool supportsVideoTrimming = false,
  bool supportsPendingResult = false,
  bool supportsOrderedSelection = false,
  bool supportsExif = true,
  bool supportsExifWrite = false,
  bool supportsSaveToGallery = false,
  String platform = 'test',
}) => MediaPickerCapabilities(
  platform: platform,
  canPick: canPick,
  canCapture: canCapture,
  supportsVideo: supportsVideo,
  supportsMultiSelect: true,
  supportsOrderedSelection: supportsOrderedSelection,
  supportsHeicOutput: supportsHeicOutput,
  supportsWebpOutput: supportsWebpOutput,
  supportsVideoThumbnails: supportsVideoThumbnails,
  supportsVideoTrimming: supportsVideoTrimming,
  supportsPendingResult: supportsPendingResult,
  supportsExif: supportsExif,
  supportsExifWrite: supportsExifWrite,
  supportsSaveToGallery: supportsSaveToGallery,
);

PickedAsset _asset(String name, {MediaKind kind = MediaKind.image}) =>
    PickedAsset(
      path: '/tmp/$name',
      uri: 'file:///tmp/$name',
      kind: kind,
      mimeType: kind == MediaKind.video ? 'video/mp4' : 'image/jpeg',
      width: 100,
      height: 50,
      fileSize: 1234,
      fileName: name,
      durationMs: kind == MediaKind.video ? 5000 : 0,
      readBytes: () async => Uint8List.fromList([1, 2, 3]),
    );

void main() {
  group('validatePickOptions', () {
    test('accepts and normalises defaults', () {
      final o = validatePickOptions(const PickMediaOptions());
      expect(o.mediaKinds, [MediaKind.image]);
      expect(o.selectionLimit, 1);
      expect(o.orderedSelection, isFalse);
      expect(o.processing, MediaProcessingOptions.none);
      expect(o.processing.maxWidth, isNull);
      expect(o.processing.maxHeight, isNull);
      expect(o.processing.quality, 0.85);
      expect(o.processing.format, OutputFormat.original);
      expect(o.processing.includeExif, isFalse);
      expect(o.processing.maxVideoDuration, isNull);
      expect(o.allowsImages, isTrue);
      expect(o.allowsVideos, isFalse);
    });

    test('deduplicates media kinds while keeping order', () {
      final o = validatePickOptions(
        const PickMediaOptions(
          mediaKinds: [
            MediaKind.video,
            MediaKind.image,
            MediaKind.video,
            MediaKind.image,
          ],
          selectionLimit: null,
          orderedSelection: true,
          processing: MediaProcessingOptions(
            maxWidth: 1920,
            maxHeight: 1080,
            quality: 0.5,
            format: OutputFormat.png,
            includeExif: true,
            maxVideoDuration: Duration(seconds: 12),
          ),
        ),
      );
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
      expect(o.processing.maxVideoDuration, const Duration(seconds: 12));
    });

    test('rejects out-of-range values with E_INVALID_OPTIONS', () {
      const badProcessing = <MediaProcessingOptions>[
        MediaProcessingOptions(quality: -0.01),
        MediaProcessingOptions(quality: 1.01),
        MediaProcessingOptions(quality: double.nan),
        MediaProcessingOptions(quality: double.infinity),
        MediaProcessingOptions(maxWidth: 0),
        MediaProcessingOptions(maxHeight: -5),
        MediaProcessingOptions(maxVideoDuration: Duration.zero),
        MediaProcessingOptions(maxVideoDuration: Duration(seconds: -1)),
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
          throwsA(
            isA<MediaPickerException>().having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.invalidOptions,
            ),
          ),
          reason: '$options',
        );
      }
    });

    test('accepts boundary values', () {
      expect(
        validatePickOptions(
          const PickMediaOptions(
            selectionLimit: 1,
            processing: MediaProcessingOptions(
              quality: 0,
              maxWidth: 1,
              maxVideoDuration: Duration(milliseconds: 1),
            ),
          ),
        ),
        isA<PickMediaOptions>(),
      );
      expect(
        validatePickOptions(
          const PickMediaOptions(
            selectionLimit: null,
            processing: MediaProcessingOptions(quality: 1),
          ),
        ).selectionLimit,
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
      expect(o.processing, MediaProcessingOptions.none);
    });

    test('rejects invalid values', () {
      final invalid = <CaptureMediaOptions>[
        const CaptureMediaOptions(maxDuration: Duration.zero),
        const CaptureMediaOptions(maxDuration: Duration(seconds: -1)),
        const CaptureMediaOptions(
          processing: MediaProcessingOptions(maxWidth: 0),
        ),
        const CaptureMediaOptions(
          processing: MediaProcessingOptions(maxHeight: -1),
        ),
        const CaptureMediaOptions(
          processing: MediaProcessingOptions(quality: -1),
        ),
        const CaptureMediaOptions(
          processing: MediaProcessingOptions(quality: 2),
        ),
        const CaptureMediaOptions(
          processing: MediaProcessingOptions(quality: double.nan),
        ),
        const CaptureMediaOptions(
          processing: MediaProcessingOptions(maxVideoDuration: Duration.zero),
        ),
      ];
      for (final options in invalid) {
        expect(
          () => validateCaptureOptions(options),
          throwsA(
            isA<MediaPickerException>().having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.invalidOptions,
            ),
          ),
          reason: '$options',
        );
      }
    });

    test('accepts a positive maxDuration', () {
      final o = validateCaptureOptions(
        const CaptureMediaOptions(maxDuration: Duration(seconds: 15)),
      );
      expect(o.maxDuration, const Duration(seconds: 15));
    });
  });

  group('presets', () {
    test('pick presets select the right media kinds', () {
      expect(PickMediaOptions.photo().mediaKinds, [MediaKind.image]);
      expect(PickMediaOptions.photo().selectionLimit, 1);
      expect(PickMediaOptions.video().mediaKinds, [MediaKind.video]);
      expect(PickMediaOptions.mixed().mediaKinds, [
        MediaKind.image,
        MediaKind.video,
      ]);
      final mixed = PickMediaOptions.mixed(
        selectionLimit: null,
        orderedSelection: true,
        processing: const MediaProcessingOptions(maxWidth: 1200),
      );
      expect(mixed.selectionLimit, isNull);
      expect(mixed.orderedSelection, isTrue);
      expect(mixed.processing.maxWidth, 1200);
    });

    test('capture presets build photo and video options', () {
      final photo = CaptureMediaOptions.photo(
        camera: CameraDevice.front,
        processing: const MediaProcessingOptions(maxWidth: 800),
      );
      expect(photo.kind, MediaKind.image);
      expect(photo.camera, CameraDevice.front);
      expect(photo.maxDuration, isNull);
      expect(photo.processing.maxWidth, 800);

      final video = CaptureMediaOptions.video(
        maxDuration: const Duration(seconds: 30),
        processing: const MediaProcessingOptions(
          maxVideoDuration: Duration(seconds: 20),
        ),
      );
      expect(video.kind, MediaKind.video);
      expect(video.maxDuration, const Duration(seconds: 30));
      expect(video.processing.maxVideoDuration, const Duration(seconds: 20));
    });
  });

  group('value objects', () {
    test('copyWith can set and clear nullable fields', () {
      const base = MediaProcessingOptions(maxWidth: 100, maxHeight: 200);
      final widened = base.copyWith(maxWidth: 300);
      expect(widened.maxWidth, 300);
      expect(widened.maxHeight, 200);
      final cleared = widened.copyWith(maxWidth: null);
      expect(cleared.maxWidth, isNull);
      expect(cleared.maxHeight, 200);
      expect(cleared.resizes, isTrue);
      expect(const MediaProcessingOptions().resizes, isFalse);
      expect(const MediaProcessingOptions().isPassthrough, isTrue);
      expect(const MediaProcessingOptions(maxWidth: 10).isPassthrough, isFalse);
      expect(
        const MediaProcessingOptions(format: OutputFormat.jpeg).isPassthrough,
        isFalse,
      );
      final trimmed = const MediaProcessingOptions().copyWith(
        maxVideoDuration: const Duration(seconds: 3),
      );
      expect(trimmed.maxVideoDuration, const Duration(seconds: 3));
      expect(trimmed.copyWith(maxVideoDuration: null).maxVideoDuration, isNull);
    });

    test('options implement ==, hashCode and toString', () {
      const a = PickMediaOptions(
        mediaKinds: [MediaKind.image, MediaKind.video],
        selectionLimit: null,
        processing: MediaProcessingOptions(
          maxWidth: 10,
          quality: 0.5,
          maxVideoDuration: Duration(seconds: 4),
        ),
      );
      final b = const PickMediaOptions(
        mediaKinds: [MediaKind.image, MediaKind.video],
        selectionLimit: null,
        processing: MediaProcessingOptions(
          maxWidth: 10,
          quality: 0.5,
          maxVideoDuration: Duration(seconds: 4),
        ),
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a.toString(), contains('video'));
      expect(a.copyWith(selectionLimit: 4).selectionLimit, 4);
      expect(a.copyWith(processing: null).processing, a.processing);
      expect(
        a.copyWith(mediaKinds: const [MediaKind.image]).allowsVideos,
        isFalse,
      );

      const c = CaptureMediaOptions(
        kind: MediaKind.video,
        maxDuration: Duration(seconds: 5),
        processing: MediaProcessingOptions(format: OutputFormat.heic),
      );
      expect(c, c.copyWith());
      expect(c.hashCode, c.copyWith().hashCode);
      expect(c.toString(), contains('Duration'));
      expect(c.copyWith(maxDuration: null).maxDuration, isNull);
      expect(c.copyWith(camera: CameraDevice.front).camera, CameraDevice.front);

      const capsA = _allCaps;
      const capsB = MediaPickerCapabilities(
        platform: 'test',
        canPick: true,
        canCapture: true,
        supportsVideo: true,
        supportsMultiSelect: true,
        supportsOrderedSelection: true,
        supportsHeicOutput: true,
        supportsWebpOutput: true,
        supportsVideoThumbnails: true,
        supportsVideoTrimming: true,
        supportsPendingResult: true,
        supportsExif: true,
        supportsExifWrite: true,
        supportsSaveToGallery: true,
      );
      expect(capsA, capsB);
      expect(capsA.hashCode, capsB.hashCode);
      expect(capsA.toString(), contains('platform: test'));
      expect(capsA.toString(), contains('supportsWebpOutput: true'));
      expect(capsA == MediaPickerCapabilities.none, isFalse);
    });

    test('OutputFormat parses webp and unknown values', () {
      expect(OutputFormat.parse('webp'), OutputFormat.webp);
      expect(OutputFormat.parse('heic'), OutputFormat.heic);
      expect(OutputFormat.parse('wat'), OutputFormat.original);
    });
  });

  group('ExifMetadata', () {
    test('normalises Apple grouped metadata', () {
      final exif = ExifMetadata.fromMap({
        'PixelWidth': 4032,
        'PixelHeight': 3024,
        'Orientation': 6,
        'Make': 'Apple',
        'FNumber': 1.8,
        'ExposureTime': 0.008,
        'FocalLength': 4.2,
        'ISOSpeedRatings': [80],
        'Exif': {'DateTimeOriginal': '2026:12:20 10:30:00', 'FNumber': 1.8},
        'TIFF': {
          'Make': 'Apple',
          'Model': 'iPhone 17',
          'DateTime': '2026:12:20 10:30:00',
        },
        'GPS': {'Latitude': 37.7749, 'Longitude': -122.4194},
      });
      expect(exif.make, 'Apple');
      expect(exif.model, 'iPhone 17');
      expect(exif.dateTime, '2026:12:20 10:30:00');
      expect(exif.dateTimeOriginal, '2026:12:20 10:30:00');
      expect(exif.width, 4032);
      expect(exif.height, 3024);
      expect(exif.orientation, 6);
      expect(exif.iso, 80);
      expect(exif.fNumber, 1.8);
      expect(exif.exposureTime, 0.008);
      expect(exif.focalLength, 4.2);
      expect(exif.raw['PixelWidth'], 4032);
    });

    test('normalises Android flat string attributes and rationals', () {
      final exif = ExifMetadata.fromMap({
        'Make': 'Google',
        'Model': 'Pixel 9',
        'DateTimeOriginal': '2026-12-20 11:00:00',
        'ImageWidth': '4080',
        'ImageHeight': '3072',
        'Orientation': 1,
        'FNumber': '1.68',
        'ExposureTime': '1/125',
        'FocalLength': '6.9',
        'ISOSpeedRatings': '100',
        'GPSLatitude': '37/1,46/1,2964/100',
        'GPSLongitude': '122/1,25/1,1236/100',
        'GPSAltitude': '15/1',
      });
      expect(exif.make, 'Google');
      expect(exif.model, 'Pixel 9');
      expect(exif.width, 4080);
      expect(exif.height, 3072);
      expect(exif.iso, 100);
      expect(exif.fNumber, 1.68);
      expect(exif.exposureTime, closeTo(0.008, 1e-9));
      expect(exif.focalLength, 6.9);
      expect(exif.gpsLatitude, closeTo(37 + 46 / 60 + 29.64 / 3600, 1e-6));
      expect(exif.gpsLongitude, closeTo(122 + 25 / 60 + 12.36 / 3600, 1e-6));
      expect(exif.gpsAltitude, 15);
      expect(exif.dateTimeOriginal, '2026-12-20 11:00:00');
      expect(exif.orientation, 1);
    });

    test('normalises negative rationals and plain decimals', () {
      final exif = ExifMetadata.fromMap({
        'GPSLatitude': '-33.8688',
        'GPSLongitude': '-151/1',
        'ExposureTime': '0.02',
      });
      expect(exif.gpsLatitude, -33.8688);
      expect(exif.gpsLongitude, -151);
      expect(exif.exposureTime, 0.02);
    });

    test('handles missing values and toMap round-trip', () {
      const empty = ExifMetadata();
      expect(empty.toMap(), isEmpty);
      expect(empty.toString(), contains('ExifMetadata'));
      final exif = ExifMetadata.fromMap({'Make': 'Nitro', 'ImageWidth': '10'});
      expect(exif.toMap(), {'Make': 'Nitro', 'ImageWidth': 10});
      expect(exif, ExifMetadata.fromMap({'Make': 'Nitro', 'ImageWidth': 10}));
      expect(
        exif.hashCode,
        ExifMetadata.fromMap({'Make': 'Nitro', 'ImageWidth': 10}).hashCode,
      );
      expect(exif == ExifMetadata.fromMap({'Make': 'Other'}), isFalse);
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
      expect(asset.extension, 'jpg');
      expect(await asset.readBytes(), [1, 2, 3]);
      expect(asset.duration, Duration.zero);

      final picked = PickResult.picked([asset]);
      expect(picked.canceled, isFalse);
      expect(picked.hasResult, isTrue);
      expect(picked.assets.single, same(asset));
      expect(picked.single, same(asset));
      expect(picked.toString(), contains('a.jpg'));
      expect(() => picked.assets.add(asset), throwsUnsupportedError);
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
      expect(webAsset.extension, 'png');
      expect(await webAsset.readBytes(), isEmpty);

      final noReader = PickedAsset(
        uri: 'blob:x',
        kind: MediaKind.image,
        mimeType: 'image/png',
        width: 1,
        height: 1,
        fileSize: 2,
        fileName: 'x',
      );
      expect(noReader.extension, '');
      await expectLater(
        noReader.readBytes(),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedOperation,
          ),
        ),
      );
    });

    test('openRead chunks and slices bytes from a fallback reader', () async {
      final bytes = Uint8List.fromList(List.generate(10, (i) => i));
      final asset = PickedAsset(
        uri: 'blob:fallback',
        kind: MediaKind.image,
        mimeType: 'image/png',
        width: 1,
        height: 1,
        fileSize: bytes.length,
        fileName: 'fallback.png',
        readBytes: () async => bytes,
      );
      final chunks = await asset.openRead(chunkSize: 3).toList();
      expect(chunks.map((c) => c.length), [3, 3, 3, 1]);
      expect(chunks.expand((c) => c), bytes);
      expect(chunks.every((c) => c.length <= 3), isTrue);

      final ranged =
          await asset.openRead(start: 2, end: 8, chunkSize: 2).toList();
      expect(ranged.map((c) => c.length), [2, 2, 2]);
      expect(ranged.expand((c) => c), [2, 3, 4, 5, 6, 7]);
      expect(await asset.readRange(1, 4), [1, 2, 3]);
      expect(await asset.readRange(5), [5, 6, 7, 8, 9]);
      expect(await asset.readRange(3, 3), isEmpty);
      expect(await asset.readRange(bytes.length, bytes.length), isEmpty);
      expect(await asset.openRead(start: bytes.length).toList(), isEmpty);
    });

    test('openRead uses the backend stream and enforces chunk size', () async {
      int? seenStart;
      int? seenEnd;
      int? seenChunk;
      final asset = PickedAsset(
        uri: 'blob:stream',
        kind: MediaKind.image,
        mimeType: 'image/png',
        width: 1,
        height: 1,
        fileSize: 7,
        fileName: 'stream.png',
        openRead: ({int? start, int? end, required int chunkSize}) {
          seenStart = start;
          seenEnd = end;
          seenChunk = chunkSize;
          final all = [1, 2, 3, 4, 5, 6, 7];
          final from = start ?? 0;
          final to = end ?? all.length;
          return Stream.fromIterable([
            Uint8List.fromList(all.sublist(from, to)),
          ]);
        },
      );
      final chunks = await asset.openRead(chunkSize: 3).toList();
      expect(seenStart, 0);
      expect(seenEnd, 7);
      expect(seenChunk, 3);
      expect(chunks.map((c) => c.toList()), [
        [1, 2, 3],
        [4, 5, 6],
        [7],
      ]);
      expect(await asset.readBytes(), [1, 2, 3, 4, 5, 6, 7]);
      expect(await asset.readRange(2, 5), [3, 4, 5]);
    });

    test('openRead rejects invalid chunk sizes and byte ranges', () async {
      final asset = _asset('range.jpg');
      Matcher invalidOptions() => throwsA(
        isA<MediaPickerException>().having(
          (e) => e.code,
          'code',
          MediaPickerErrorCode.invalidOptions,
        ),
      );
      expect(() => asset.openRead(chunkSize: 0), invalidOptions());
      expect(() => asset.openRead(chunkSize: -1), invalidOptions());
      expect(() => asset.openRead(start: -1), invalidOptions());
      expect(() => asset.openRead(start: 2, end: 1), invalidOptions());
      expect(() => asset.openRead(end: asset.fileSize + 1), invalidOptions());
      expect(() => asset.openRead(start: asset.fileSize + 1), invalidOptions());
      await expectLater(asset.readRange(-1), invalidOptions());
      await expectLater(
        asset.readRange(0, asset.fileSize + 1),
        invalidOptions(),
      );
      await expectLater(asset.readRange(4, 2), invalidOptions());
    });

    test('pipeTo streams chunks into a sink', () async {
      final asset = PickedAsset(
        uri: 'blob:sink',
        kind: MediaKind.image,
        mimeType: 'image/png',
        width: 1,
        height: 1,
        fileSize: 5,
        fileName: 'sink.png',
        openRead:
            ({int? start, int? end, required int chunkSize}) =>
                Stream.fromIterable(
                  [
                    Uint8List.fromList([1, 2]),
                    Uint8List.fromList([3, 4, 5]),
                  ].map(
                    (c) => Uint8List.sublistView(
                      c,
                      (start ?? 0).clamp(0, c.length),
                      (end ?? c.length).clamp(0, c.length),
                    ),
                  ),
                ),
      );
      final controller = StreamController<List<int>>();
      final received = <int>[];
      final done = Completer<void>();
      controller.stream.listen(received.addAll, onDone: done.complete);
      await asset.pipeTo(controller.sink);
      await controller.close();
      await done.future;
      expect(received, [1, 2, 3, 4, 5]);
    });

    test('asset equality, duration and optional metadata', () {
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
        exif: ExifMetadata.fromMap(const {'Make': 'Test'}),
      );
      expect(video.duration, const Duration(milliseconds: 3500));
      expect(video.assetId, 'abc');
      expect(video.exif!.make, 'Test');
      expect(video, video);
      expect(video.hashCode, video.hashCode);
      expect(MediaKind.parse('video'), MediaKind.video);
      expect(MediaKind.parse('anything'), MediaKind.image);
      expect(CameraDevice.parse('front'), CameraDevice.front);
      expect(CameraDevice.parse('other'), CameraDevice.back);
    });

    test(
      'MediaPickerException formats its code and classifies unsupported',
      () {
        const e = MediaPickerException(MediaPickerErrorCode.busy, 'busy now');
        expect(e.toString(), contains('E_BUSY'));
        expect(e.toString(), contains('busy now'));
        expect(e.isUnsupported, isFalse);
        expect(e.cause, isNull);
        const withCause = MediaPickerException(
          MediaPickerErrorCode.processingFailed,
          'bad',
          cause: 'original',
        );
        expect(withCause.cause, 'original');
        expect(
          const MediaPickerException(
            MediaPickerErrorCode.unsupportedFormat,
            'x',
          ).isUnsupported,
          isTrue,
        );
        expect(
          const MediaPickerException(
            MediaPickerErrorCode.notImplemented,
            'x',
          ).isUnsupported,
          isTrue,
        );
        expect(
          const MediaPickerException(
            MediaPickerErrorCode.unsupportedOperation,
            'x',
          ).isUnsupported,
          isTrue,
        );
        expect(
          const MediaPickerException(
            MediaPickerErrorCode.cameraUnavailable,
            'x',
          ).isUnsupported,
          isTrue,
        );
        expect(
          const MediaPickerException(
            MediaPickerErrorCode.canceled,
            'x',
          ).isUnsupported,
          isFalse,
        );
      },
    );
  });

  group('MediaPicker facade', () {
    test(
      'caches capabilities, refreshes and passes validated options through',
      () async {
        final fake = FakeMediaPickerPlatform(
          capabilitiesValue: _allCaps,
          pickResult: PickResult.picked([_asset('a.jpg')]),
        );
        final picker = MediaPicker(platform: fake);
        expect((await picker.capabilities).platform, 'test');
        expect((await picker.capabilities).canPick, isTrue);
        expect(fake.capabilitiesCalls, 1);

        fake.capabilitiesValue = _caps(canPick: false);
        await picker.refreshCapabilities();
        expect(fake.capabilitiesCalls, 2);
        expect((await picker.capabilities).canPick, isFalse);

        fake.capabilitiesValue = _allCaps;
        await picker.refreshCapabilities();

        final result = await picker.pick(
          const PickMediaOptions(
            mediaKinds: [MediaKind.image, MediaKind.image, MediaKind.video],
            selectionLimit: null,
            processing: MediaProcessingOptions(
              maxWidth: 64,
              maxVideoDuration: Duration(seconds: 5),
            ),
          ),
        );
        expect(result.assets.single.fileName, 'a.jpg');
        expect(fake.lastPickOptions!.mediaKinds, [
          MediaKind.image,
          MediaKind.video,
        ]);
        expect(fake.lastPickOptions!.selectionLimit, isNull);
        expect(fake.lastPickOptions!.orderedSelection, isFalse);
        expect(fake.lastPickOptions!.processing.maxWidth, 64);
        expect(
          fake.lastPickOptions!.processing.maxVideoDuration,
          const Duration(seconds: 5),
        );

        await picker.capture(
          const CaptureMediaOptions(
            kind: MediaKind.video,
            maxDuration: Duration(seconds: 9),
            processing: MediaProcessingOptions(
              maxVideoDuration: Duration(seconds: 4),
            ),
          ),
        );
        expect(fake.lastCaptureOptions!.kind, MediaKind.video);
        expect(
          fake.lastCaptureOptions!.maxDuration,
          const Duration(seconds: 9),
        );
        expect(
          fake.lastCaptureOptions!.processing.maxVideoDuration,
          const Duration(seconds: 4),
        );
      },
    );

    test(
      'rejects HEIC and WebP where the platform cannot encode them',
      () async {
        final fake = FakeMediaPickerPlatform(capabilitiesValue: _caps());
        final picker = MediaPicker(platform: fake);
        await expectLater(
          picker.pick(
            const PickMediaOptions(
              processing: MediaProcessingOptions(format: OutputFormat.heic),
            ),
          ),
          throwsA(
            isA<MediaPickerException>()
                .having(
                  (e) => e.code,
                  'code',
                  MediaPickerErrorCode.unsupportedFormat,
                )
                .having((e) => e.message, 'message', contains('HEIC')),
          ),
        );
        await expectLater(
          picker.capture(
            const CaptureMediaOptions(
              processing: MediaProcessingOptions(format: OutputFormat.webp),
            ),
          ),
          throwsA(
            isA<MediaPickerException>()
                .having(
                  (e) => e.code,
                  'code',
                  MediaPickerErrorCode.unsupportedFormat,
                )
                .having((e) => e.message, 'message', contains('WebP')),
          ),
        );
        await expectLater(
          picker.processBytes(
            Uint8List(1),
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
          picker.processFile(
            '/tmp/x.png',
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
        expect(fake.lastPickOptions, isNull);
        expect(fake.lastCaptureOptions, isNull);
        expect(fake.lastProcessingOptions, isNull);

        fake.capabilitiesValue = _caps(
          supportsHeicOutput: true,
          supportsWebpOutput: true,
        );
        final picker2 = MediaPicker(platform: fake);
        await picker2.pick(
          const PickMediaOptions(
            processing: MediaProcessingOptions(format: OutputFormat.heic),
          ),
        );
        expect(fake.lastPickOptions!.processing.format, OutputFormat.heic);
        await picker2.processBytes(
          Uint8List(1),
          'png',
          const MediaProcessingOptions(format: OutputFormat.webp),
        );
        expect(fake.lastProcessingOptions!.format, OutputFormat.webp);
      },
    );

    test('rejects video trimming where the platform cannot trim', () async {
      final fake = FakeMediaPickerPlatform(capabilitiesValue: _caps());
      final picker = MediaPicker(platform: fake);
      const options = PickMediaOptions(
        mediaKinds: [MediaKind.video],
        processing: MediaProcessingOptions(
          maxVideoDuration: Duration(seconds: 3),
        ),
      );
      await expectLater(
        picker.pick(options),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedOperation,
          ),
        ),
      );
      await expectLater(
        picker.processUri(
          'file:///tmp/v.mp4',
          const MediaProcessingOptions(maxVideoDuration: Duration(seconds: 3)),
        ),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedOperation,
          ),
        ),
      );
      expect(fake.lastPickOptions, isNull);
      expect(fake.lastProcessUri, isNull);
      await expectLater(
        picker.processFile(
          '/tmp/v.mp4',
          const MediaProcessingOptions(maxVideoDuration: Duration(seconds: 3)),
        ),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedOperation,
          ),
        ),
      );

      // Capturing a video with maxDuration enforces it through trimming.
      await expectLater(
        picker.capture(
          CaptureMediaOptions.video(maxDuration: const Duration(seconds: 5)),
        ),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedOperation,
          ),
        ),
      );
      expect(fake.lastCaptureOptions, isNull);

      fake.capabilitiesValue = _caps(supportsVideoTrimming: true);
      final picker2 = MediaPicker(platform: fake);
      await picker2.pick(options);
      expect(
        fake.lastPickOptions!.processing.maxVideoDuration,
        const Duration(seconds: 3),
      );

      fake.captureResult = PickResult.picked([_asset('v.mp4')]);
      await picker2.capture(
        CaptureMediaOptions.video(
          maxDuration: const Duration(seconds: 5),
          processing: const MediaProcessingOptions(maxWidth: 720),
        ),
      );
      expect(fake.lastCaptureOptions!.maxDuration, const Duration(seconds: 5));
      expect(fake.lastCaptureOptions!.processing.maxWidth, 720);
      expect(
        fake.lastCaptureOptions!.processing.maxVideoDuration,
        const Duration(seconds: 5),
      );

      // An explicit processing limit wins over the camera hint.
      await picker2.capture(
        CaptureMediaOptions.video(
          maxDuration: const Duration(seconds: 5),
          processing: const MediaProcessingOptions(
            maxVideoDuration: Duration(seconds: 2),
          ),
        ),
      );
      expect(
        fake.lastCaptureOptions!.processing.maxVideoDuration,
        const Duration(seconds: 2),
      );
    });

    test('rejects pick and capture the platform cannot do', () async {
      final fake = FakeMediaPickerPlatform(
        capabilitiesValue: MediaPickerCapabilities.none,
      );
      final picker = MediaPicker(platform: fake);
      await expectLater(
        picker.pick(),
        throwsA(
          isA<MediaPickerException>()
              .having(
                (e) => e.code,
                'code',
                MediaPickerErrorCode.unsupportedOperation,
              )
              .having((e) => e.isUnsupported, 'isUnsupported', isTrue),
        ),
      );
      await expectLater(
        picker.capture(),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedOperation,
          ),
        ),
      );
      await expectLater(picker.getPendingResult(), completion(isNull));
      expect(fake.lastPickOptions, isNull);
      expect(fake.lastCaptureOptions, isNull);
    });

    test('rejects video capture where video is unsupported', () async {
      final fake = FakeMediaPickerPlatform(
        capabilitiesValue: _caps(supportsVideo: false),
      );
      final picker = MediaPicker(platform: fake);
      await expectLater(
        picker.capture(CaptureMediaOptions.video()),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedMedia,
          ),
        ),
      );
    });

    test(
      'getPendingResult distinguishes none, canceled, picked and pending',
      () async {
        final fake = FakeMediaPickerPlatform(capabilitiesValue: _allCaps);
        final picker = MediaPicker(platform: fake);

        // nothing pending
        expect(await picker.getPendingResult(), isNull);

        // pending but the request is still open after the timeout
        fake.hasPendingPickValue = true;
        fake.pendingResult = null;
        expect(
          await picker.getPendingResult(
            timeout: const Duration(milliseconds: 5),
          ),
          isNull,
        );
        expect(fake.lastPendingTimeout, const Duration(milliseconds: 5));

        // canceled
        fake.pendingResult = const PickResult.canceled();
        final canceled = await picker.getPendingResult();
        expect(canceled!.canceled, isTrue);
        // consumed
        expect(await picker.getPendingResult(), isNull);

        // picked
        fake.pendingResult = PickResult.picked([_asset('p.jpg')]);
        final picked = await picker.getPendingResult();
        expect(picked!.single!.fileName, 'p.jpg');
      },
    );

    test('getPendingResult is a no-op where unsupported', () async {
      final fake = FakeMediaPickerPlatform(capabilitiesValue: _caps());
      final picker = MediaPicker(platform: fake);
      expect(await picker.getPendingResult(), isNull);
      expect(fake.lastPendingTimeout, isNull);
    });

    test(
      'processBytes and processUri validate before touching the backend',
      () async {
        final fake = FakeMediaPickerPlatform(capabilitiesValue: _allCaps);
        final picker = MediaPicker(platform: fake);
        await expectLater(
          picker.processBytes(
            Uint8List(0),
            'png',
            const MediaProcessingOptions(quality: 2),
          ),
          throwsA(
            isA<MediaPickerException>().having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.invalidOptions,
            ),
          ),
        );
        expect(fake.lastProcessingOptions, isNull);

        final asset = await picker.processBytes(
          Uint8List(4),
          'jpg',
          const MediaProcessingOptions(maxWidth: 32),
        );
        expect(asset.fileName, 'processed.jpg');
        expect(fake.lastProcessedBytes, [0, 0, 0, 0]);
        expect(fake.lastProcessedExtension, 'jpg');
        expect(fake.lastProcessingOptions!.maxWidth, 32);

        final viaUri = await picker.processUri(
          'file:///tmp/a.jpg',
          const MediaProcessingOptions(maxHeight: 20),
        );
        expect(viaUri.fileName, 'processed-uri.jpg');
        expect(fake.lastProcessUri, 'file:///tmp/a.jpg');
        expect(fake.lastProcessingOptions!.maxHeight, 20);

        final viaFile = await picker.processFile('/tmp/b.jpg');
        expect(viaFile.fileName, 'processed.jpg');
        expect(fake.lastProcessFile, '/tmp/b.jpg');
      },
    );

    test(
      'generateThumbnail downscales images and deletes the cache file',
      () async {
        final fake = FakeMediaPickerPlatform(
          capabilitiesValue: _allCaps,
          processedAsset: PickedAsset(
            path: '/tmp/thumb.jpg',
            uri: 'file:///tmp/thumb.jpg',
            kind: MediaKind.image,
            mimeType: 'image/jpeg',
            width: 64,
            height: 32,
            fileSize: 3,
            fileName: 'thumb.jpg',
            readBytes: () async => Uint8List.fromList([9, 8, 7]),
          ),
        );
        final picker = MediaPicker(platform: fake);
        final bytes = await picker.generateThumbnail(
          _asset('big.png'),
          maxDimension: 64,
        );
        expect(bytes, [9, 8, 7]);
        expect(fake.lastProcessedExtension, 'png');
        expect(fake.lastProcessingOptions!.format, OutputFormat.jpeg);
        expect(fake.lastProcessingOptions!.maxWidth, 64);
        expect(fake.lastProcessingOptions!.maxHeight, 64);
        expect(fake.lastProcessingOptions!.quality, 0.8);
        expect(fake.deletedAssets.single.path, '/tmp/thumb.jpg');
        expect(fake.thumbnailAssets, isEmpty);
      },
    );

    test('generateThumbnail delegates video frames using capability', () async {
      final video = _asset('clip.mp4', kind: MediaKind.video);
      final unsupported = FakeMediaPickerPlatform(capabilitiesValue: _caps());
      await expectLater(
        MediaPicker(platform: unsupported).generateThumbnail(video),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedOperation,
          ),
        ),
      );
      expect(unsupported.thumbnailAssets, isEmpty);

      final fake = FakeMediaPickerPlatform(
        capabilitiesValue: _caps(supportsVideoThumbnails: true),
        thumbnailResult: Uint8List.fromList([1, 1]),
      );
      final picker = MediaPicker(platform: fake);
      final bytes = await picker.generateThumbnail(
        video,
        maxDimension: 128,
        at: const Duration(seconds: 2),
      );
      expect(bytes, [1, 1]);
      expect(fake.thumbnailAssets.single, same(video));
      expect(fake.lastThumbnailMaxDimension, 128);
      expect(fake.lastThumbnailTimeMs, 2000);
    });

    test('generateThumbnail validates arguments', () async {
      final fake = FakeMediaPickerPlatform(capabilitiesValue: _allCaps);
      final picker = MediaPicker(platform: fake);
      final asset = _asset('a.jpg');
      for (final run in <Future<Object?> Function()>[
        () => picker.generateThumbnail(asset, maxDimension: 0),
        () => picker.generateThumbnail(asset, quality: 1.5),
        () => picker.generateThumbnail(asset, at: const Duration(seconds: -1)),
      ]) {
        await expectLater(
          run(),
          throwsA(
            isA<MediaPickerException>().having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.invalidOptions,
            ),
          ),
        );
      }
      expect(fake.lastProcessingOptions, isNull);
    });

    test('deleteAsset and saveAsset delegate to the backend', () async {
      final fake = FakeMediaPickerPlatform(capabilitiesValue: _allCaps);
      final picker = MediaPicker(platform: fake);
      final asset = _asset('a.jpg');
      await picker.deleteAsset(asset);
      expect(fake.deletedAssets.single, same(asset));
      await picker.saveAsset(asset, path: '/tmp/saved.jpg');
      expect(fake.savedAssets.single, same(asset));
      expect(fake.lastSavedPath, '/tmp/saved.jpg');
      expect(await picker.clearCache(), 0);
    });

    test('clearCache and debugSetPlatform', () async {
      final fake = FakeMediaPickerPlatform(
        capabilitiesValue: _allCaps,
        clearCacheResult: 3,
      );
      final picker = MediaPicker(platform: fake);
      expect(await picker.clearCache(), 3);

      final other = FakeMediaPickerPlatform(capabilitiesValue: _allCaps);
      picker.debugSetPlatform(other);
      expect(picker.platform, same(other));
      picker.debugSetPlatform(null);
      expect(picker.platform, isA<MediaPickerPlatform>());
    });

    group('cancellation', () {
      test('pre-canceled token rejects before the backend is called', () async {
        final fake = FakeMediaPickerPlatform(capabilitiesValue: _allCaps);
        final picker = MediaPicker(platform: fake);
        final token = PickCancelToken()..cancel();
        expect(token.isCanceled, isTrue);
        await expectLater(
          picker.pickWithCancel(const PickMediaOptions(), token),
          throwsA(
            isA<MediaPickerException>().having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.canceled,
            ),
          ),
        );
        expect(fake.lastPickOptions, isNull);
        await expectLater(
          picker.captureWithCancel(const CaptureMediaOptions(), token),
          throwsA(
            isA<MediaPickerException>().having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.canceled,
            ),
          ),
        );
        expect(fake.lastCaptureOptions, isNull);
      });

      test(
        'cancelling while pending completes with E_CANCELED and swallows the late result',
        () async {
          final fake = _ControlledPickPlatform();
          final picker = MediaPicker(platform: fake);
          final token = PickCancelToken();
          final future = picker.pickWithCancel(const PickMediaOptions(), token);
          await Future<void>.delayed(Duration.zero);
          expect(fake.lastPickOptions, isNotNull);
          token.cancel();
          token.cancel(); // idempotent
          await expectLater(
            future,
            throwsA(
              isA<MediaPickerException>().having(
                (e) => e.code,
                'code',
                MediaPickerErrorCode.canceled,
              ),
            ),
          );
          await Future<void>.delayed(Duration.zero);
          expect(fake.cancelActivePickerCalls, 1);
          // The native call finishes later; its result (or error) is ignored.
          fake.pickCompleter!.completeError('late failure');
          await Future<void>.delayed(Duration.zero);
        },
      );

      test('late success after cancel is ignored', () async {
        final fake = _ControlledPickPlatform();
        final picker = MediaPicker(platform: fake);
        final token = PickCancelToken();
        final future = picker.pickWithCancel(const PickMediaOptions(), token);
        await Future<void>.delayed(Duration.zero);
        token.cancel();
        await expectLater(
          future,
          throwsA(
            isA<MediaPickerException>().having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.canceled,
            ),
          ),
        );
        fake.pickCompleter!.complete(PickResult.picked([_asset('late.jpg')]));
        await Future<void>.delayed(Duration.zero);
        expect(token.whenCanceled, completes);
      });

      test('uncancelled token returns the normal result', () async {
        final fake = _ControlledPickPlatform();
        final picker = MediaPicker(platform: fake);
        final token = PickCancelToken();
        final future = picker.pickWithCancel(const PickMediaOptions(), token);
        await Future<void>.delayed(Duration.zero);
        fake.pickCompleter!.complete(PickResult.picked([_asset('ok.jpg')]));
        final result = await future;
        expect(result.single!.fileName, 'ok.jpg');
        expect(token.isCanceled, isFalse);
      });

      test(
        'top-level pickMediaWithCancel routes to the default instance',
        () async {
          final fake = _ControlledPickPlatform();
          debugSetMediaPickerPlatform(fake);
          addTearDown(() => debugSetMediaPickerPlatform(null));
          final token = PickCancelToken()..cancel();
          await expectLater(
            pickMediaWithCancel(const PickMediaOptions(), token),
            throwsA(
              isA<MediaPickerException>().having(
                (e) => e.code,
                'code',
                MediaPickerErrorCode.canceled,
              ),
            ),
          );
          await expectLater(
            captureMediaWithCancel(const CaptureMediaOptions(), token),
            throwsA(
              isA<MediaPickerException>().having(
                (e) => e.code,
                'code',
                MediaPickerErrorCode.canceled,
              ),
            ),
          );
          expect(fake.lastPickOptions, isNull);
        },
      );
    });

    test('pruneCache validates its limits and delegates', () async {
      final fake = FakeMediaPickerPlatform(
        capabilitiesValue: _allCaps,
        pruneResult: const CachePruneResult(removedFiles: 2, freedBytes: 4096),
      );
      final picker = MediaPicker(platform: fake);
      final result = await picker.pruneCache(
        maxAge: const Duration(hours: 1),
        maxBytes: 1024,
      );
      expect(result.removedFiles, 2);
      expect(result.freedBytes, 4096);
      expect(fake.lastPruneMaxAge, const Duration(hours: 1));
      expect(fake.lastPruneMaxBytes, 1024);
      const expected = CachePruneResult(removedFiles: 2, freedBytes: 4096);
      expect(result, expected);
      expect(result.hashCode, expected.hashCode);
      expect(result.toString(), contains('removedFiles: 2'));

      await picker.pruneCache(maxBytes: 0);
      expect(fake.lastPruneMaxAge, isNull);
      expect(fake.lastPruneMaxBytes, 0);

      for (final run in <Future<Object?> Function()>[
        () => picker.pruneCache(),
        () => picker.pruneCache(maxAge: Duration.zero),
        () => picker.pruneCache(maxAge: const Duration(seconds: -1)),
        () => picker.pruneCache(maxBytes: -1),
      ]) {
        await expectLater(
          run(),
          throwsA(
            isA<MediaPickerException>().having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.invalidOptions,
            ),
          ),
        );
      }
    });

    test('saveToGallery is gated by the platform capability', () async {
      final asset = _asset('a.jpg');
      final unsupported = FakeMediaPickerPlatform(capabilitiesValue: _caps());
      await expectLater(
        MediaPicker(platform: unsupported).saveToGallery(asset),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedOperation,
          ),
        ),
      );
      expect(unsupported.galleryAssets, isEmpty);

      final fake = FakeMediaPickerPlatform(
        capabilitiesValue: _caps(supportsSaveToGallery: true),
        saveToGalleryResult: true,
      );
      final picker = MediaPicker(platform: fake);
      expect(await picker.saveToGallery(asset), isTrue);
      expect(fake.galleryAssets.single, same(asset));

      fake.saveToGalleryResult = false;
      expect(await picker.saveToGallery(asset), isFalse);
    });

    test(
      'progress exposes backend events and resets with the platform',
      () async {
        final fake = FakeMediaPickerPlatform(capabilitiesValue: _allCaps);
        final picker = MediaPicker(platform: fake);
        final events = <PickProgress>[];
        final sub = picker.progress.listen(events.add);
        fake.emitProgress(const PickProgress(stage: PickStage.opening));
        fake.emitProgress(
          const PickProgress(
            stage: PickStage.processing,
            completed: 1,
            total: 2,
          ),
        );
        fake.emitProgress(
          const PickProgress(
            stage: PickStage.completed,
            completed: 2,
            total: 2,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(events.map((e) => e.stage), [
          PickStage.opening,
          PickStage.processing,
          PickStage.completed,
        ]);
        expect(events[1].fraction, 0.5);
        expect(events[0].fraction, 0);
        const completed = PickProgress(
          stage: PickStage.completed,
          completed: 2,
          total: 2,
        );
        expect(
          completed,
          const PickProgress(
            stage: PickStage.completed,
            completed: 2,
            total: 2,
          ),
        );
        expect(
          const PickProgress(stage: PickStage.failed).toString(),
          contains('failed'),
        );
        expect(PickStage.fromRaw(0), PickStage.opening);
        expect(PickStage.fromRaw(1), PickStage.processing);
        expect(PickStage.fromRaw(2), PickStage.completed);
        expect(PickStage.fromRaw(3), PickStage.canceled);
        expect(PickStage.fromRaw(4), PickStage.failed);
        expect(PickStage.fromRaw(99), PickStage.opening);

        final other = FakeMediaPickerPlatform(capabilitiesValue: _allCaps);
        picker.debugSetPlatform(other);
        expect(picker.platform, same(other));
        await sub.cancel();
      },
    );

    test('cancelActivePicker delegates to the backend', () async {
      final fake = FakeMediaPickerPlatform(
        capabilitiesValue: _allCaps,
        cancelResult: true,
      );
      final picker = MediaPicker(platform: fake);
      expect(await picker.cancelActivePicker(), isTrue);
      expect(fake.cancelActivePickerCalls, 1);
      fake.cancelResult = false;
      expect(await picker.cancelActivePicker(), isFalse);
    });

    test('importMedia dispatches path, uri and bytes sources', () async {
      final fake = FakeMediaPickerPlatform(
        capabilitiesValue: _allCaps,
        processedAsset: FakeMediaPickerPlatform.fakeAsset(fileName: 'out.png'),
      );
      final picker = MediaPicker(platform: fake);
      final pathAsset = await picker.importMedia(
        const PathMediaSource('/tmp/in.png'),
      );
      expect(pathAsset.fileName, 'out.png');
      expect(fake.lastProcessFile, '/tmp/in.png');

      final uriAsset = await picker.importMedia(
        const UriMediaSource('file:///tmp/in.png'),
      );
      expect(uriAsset.fileName, 'out.png');
      expect(fake.lastProcessUri, 'file:///tmp/in.png');

      final bytes = Uint8List.fromList([1, 2, 3]);
      final bytesAsset = await picker.importMedia(
        BytesMediaSource(bytes, 'png'),
        const MediaProcessingOptions(maxWidth: 32),
      );
      expect(bytesAsset.fileName, 'out.png');
      expect(fake.lastProcessedBytes, bytes);
      expect(fake.lastProcessedExtension, 'png');
      expect(fake.lastProcessingOptions!.maxWidth, 32);

      fake.capabilitiesValue = _caps(supportsHeicOutput: false);
      await picker.refreshCapabilities();
      await expectLater(
        picker.importMedia(
          BytesMediaSource(bytes, 'png'),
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
        picker.importMedia(const _UnknownMediaSource()),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.unsupportedOperation,
          ),
        ),
      );
    });

    test('pickStream emits started, progress, assets and finished', () async {
      final fake = _ProgressPickPlatform(
        PickResult.picked([_asset('one.jpg'), _asset('two.jpg')]),
      );
      final picker = MediaPicker(platform: fake);
      final events = await picker.pickStream().toList();
      expect(events.first, isA<PickStarted>());
      expect(events.last, isA<PickFinished>());
      final progress = events.whereType<PickProgressEvent>().toList();
      expect(progress.map((e) => e.progress.stage), [
        PickStage.opening,
        PickStage.processing,
        PickStage.processing,
        PickStage.completed,
      ]);
      final assets = events.whereType<PickAssetEvent>().toList();
      expect(assets.map((e) => e.asset.fileName), ['one.jpg', 'two.jpg']);
      expect(assets.map((e) => e.index), [0, 1]);
      expect(assets.every((e) => e.total == 2), isTrue);
      expect((events.last as PickFinished).result.assets.length, 2);
    });

    test('pickStream emits canceled on token cancellation', () async {
      final fake = _ControlledPickPlatform();
      final picker = MediaPicker(platform: fake);
      final token = PickCancelToken();
      final events = <PickEvent>[];
      final done = Completer<void>();
      final sub = picker
          .pickStream(cancelToken: token)
          .listen(events.add, onDone: done.complete);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      token.cancel();
      await done.future.timeout(const Duration(seconds: 5));
      await sub.cancel();
      expect(events.whereType<PickStarted>(), hasLength(1));
      expect(events.whereType<PickCanceled>(), hasLength(1));
      expect(events.whereType<PickFinished>(), isEmpty);
    });

    test('top-level functions route through the default instance', () async {
      final fake = FakeMediaPickerPlatform(
        capabilitiesValue: _allCaps,
        pickResult: PickResult.picked([_asset('a.jpg')]),
        captureResult: PickResult.picked([_asset('c.jpg')]),
        clearCacheResult: 3,
        processedAsset: FakeMediaPickerPlatform.fakeAsset(fileName: 'out.png'),
        thumbnailResult: Uint8List.fromList([4, 5]),
      );
      debugSetMediaPickerPlatform(fake);
      addTearDown(() => debugSetMediaPickerPlatform(null));
      expect((await mediaPickerCapabilities).platform, 'test');
      expect((await refreshMediaPickerCapabilities()).canPick, isTrue);
      expect((await pickMedia()).assets.single.fileName, 'a.jpg');
      expect((await captureMedia()).assets.single.fileName, 'c.jpg');
      expect(await clearCache(), 3);
      expect(await getPendingResult(), isNull);
      expect((await processBytes(Uint8List(1), 'png')).fileName, 'out.png');
      expect((await processFile('/tmp/x.jpg')).fileName, 'out.png');
      expect((await processUri('file:///tmp/x.jpg')).fileName, 'out.png');
      final asset = _asset('a.jpg');
      await deleteAsset(asset);
      await saveAsset(asset, path: '/tmp/y.jpg');
      expect(fake.deletedAssets, contains(asset));
      expect(fake.savedAssets, contains(asset));
      expect(
        await generateThumbnail(_asset('clip.mp4', kind: MediaKind.video)),
        [4, 5],
      );

      fake.pruneResult = const CachePruneResult(removedFiles: 1, freedBytes: 9);
      expect((await pruneCache(maxBytes: 10)).removedFiles, 1);
      fake.saveToGalleryResult = true;
      expect(await saveToGallery(asset), isTrue);
      expect(await cancelActivePicker(), isTrue);
      final events = <PickProgress>[];
      final sub = progress.listen(events.add);
      fake.emitProgress(const PickProgress(stage: PickStage.opening));
      await Future<void>.delayed(Duration.zero);
      expect(events.single.stage, PickStage.opening);
      await sub.cancel();
    });
  });
  group('roadmap APIs', () {
    test('rich processing options validate, normalize and compare', () {
      const opts = MediaProcessingOptions(
        maxDimension: 100,
        fit: ImageFit.cover,
        aspectRatio: 1,
        crop: CropRect(left: 0.1, top: 0.2, right: 0.9, bottom: 0.8),
        stripMetadata: true,
        preserveAnimation: false,
      );
      expect(opts.effectiveMaxWidth, 100);
      expect(opts.effectiveMaxHeight, 100);
      expect(opts.resizes, isTrue);
      expect(opts.isPassthrough, isFalse);
      expect(
        const MediaProcessingOptions(
          maxWidth: 50,
          maxDimension: 100,
        ).effectiveMaxWidth,
        50,
      );
      expect(
        const MediaProcessingOptions(
          maxHeight: 200,
          maxDimension: 100,
        ).effectiveMaxHeight,
        100,
      );
      expect(const MediaProcessingOptions().isPassthrough, isTrue);
      expect(
        const MediaProcessingOptions(aspectRatio: 2).isPassthrough,
        isFalse,
      );
      expect(
        const MediaProcessingOptions(
          crop: CropRect(left: 0, top: 0, right: 0.5, bottom: 0.5),
        ).isPassthrough,
        isFalse,
      );
      expect(
        const MediaProcessingOptions(stripMetadata: true).isPassthrough,
        isFalse,
      );
      expect(opts.copyWith(maxDimension: null).maxDimension, isNull);
      expect(opts.copyWith(fit: ImageFit.contain).fit, ImageFit.contain);
      expect(opts.copyWith(crop: null).crop, isNull);
      expect(opts.copyWith(aspectRatio: null).aspectRatio, isNull);
      expect(opts.copyWith(stripMetadata: false).stripMetadata, isFalse);
      expect(opts.copyWith(preserveAnimation: true).preserveAnimation, isTrue);
      expect(opts, opts.copyWith());
      expect(opts.hashCode, opts.copyWith().hashCode);
      expect(opts.toString(), contains('fit: cover'));
      const crop = CropRect(left: 0.1, top: 0.2, right: 0.9, bottom: 0.8);
      expect(CropRect.fromJson(crop.toJson()), crop);
      expect(crop.width, closeTo(0.8, 1e-9));
      expect(crop.height, closeTo(0.6, 1e-9));
      expect(crop.toString(), contains('0.1'));

      const bad = <MediaProcessingOptions>[
        MediaProcessingOptions(maxDimension: 0),
        MediaProcessingOptions(aspectRatio: 0),
        MediaProcessingOptions(aspectRatio: -1),
        MediaProcessingOptions(aspectRatio: double.nan),
        MediaProcessingOptions(aspectRatio: double.infinity),
        MediaProcessingOptions(
          crop: CropRect(left: -0.1, top: 0, right: 1, bottom: 1),
        ),
        MediaProcessingOptions(
          crop: CropRect(left: 0, top: 0, right: 1.1, bottom: 1),
        ),
        MediaProcessingOptions(
          crop: CropRect(left: 0.5, top: 0, right: 0.5, bottom: 1),
        ),
        MediaProcessingOptions(
          crop: CropRect(left: 0, top: 0.8, right: 1, bottom: 0.2),
        ),
      ];
      for (final p in bad) {
        expect(
          () => validatePickOptions(PickMediaOptions(processing: p)),
          throwsA(
            isA<MediaPickerException>().having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.invalidOptions,
            ),
          ),
        );
      }
    });

    test(
      'structured errors expose operation, retryability and details',
      () async {
        const error = MediaPickerException(
          MediaPickerErrorCode.busy,
          'busy',
          operation: MediaPickerErrorOperation.pick,
          details: {'path': '/tmp/a.jpg'},
        );
        expect(error.operation, 'pick');
        expect(error.details!['path'], '/tmp/a.jpg');
        expect(error.isRetryable, isTrue);
        expect(error.isCanceled, isFalse);
        expect(error.toString(), contains('[pick]'));
        expect(
          const MediaPickerException(
            MediaPickerErrorCode.canceled,
            'x',
          ).isCanceled,
          isTrue,
        );
        expect(
          const MediaPickerException(
            MediaPickerErrorCode.permissionDenied,
            'x',
          ).isPermissionDenied,
          isTrue,
        );
        expect(
          const MediaPickerException(
            MediaPickerErrorCode.processingFailed,
            'x',
            isRetryable: false,
          ).isRetryable,
          isFalse,
        );
        expect(
          const MediaPickerException(
            MediaPickerErrorCode.invalidOptions,
            'x',
          ).isRetryable,
          isFalse,
        );
        final tagged = const MediaPickerException(
          MediaPickerErrorCode.invalidOptions,
          'bad',
        ).withOperation(MediaPickerErrorOperation.process);
        expect(tagged.operation, 'process');
        expect(tagged.withOperation('other').operation, 'process');

        final fake = FakeMediaPickerPlatform(capabilitiesValue: _allCaps);
        final picker = MediaPicker(platform: fake);
        await expectLater(
          picker.pick(const PickMediaOptions(selectionLimit: 0)),
          throwsA(
            isA<MediaPickerException>()
                .having((e) => e.operation, 'operation', 'pick')
                .having(
                  (e) => e.code,
                  'code',
                  MediaPickerErrorCode.invalidOptions,
                ),
          ),
        );
        await expectLater(
          picker.processUri('x', const MediaProcessingOptions(maxWidth: 0)),
          throwsA(
            isA<MediaPickerException>().having(
              (e) => e.operation,
              'operation',
              'process',
            ),
          ),
        );
        await expectLater(
          picker.saveAsset(_asset('a.jpg'), path: ''),
          completes,
        );
      },
    );

    test(
      'asset handles serialize and PickedAsset release is disposable',
      () async {
        var released = 0;
        final asset = PickedAsset(
          path: '/tmp/a.jpg',
          uri: 'file:///tmp/a.jpg',
          kind: MediaKind.video,
          mimeType: 'video/mp4',
          width: 320,
          height: 240,
          fileSize: 99,
          fileName: 'a.mp4',
          durationMs: 4200,
          assetId: 'id-1',
          release: () async => released += 1,
        );
        final handle = asset.toHandle();
        expect(handle.version, PickedAssetHandle.currentVersion);
        expect(handle.fileName, 'a.mp4');
        expect(handle.kind, MediaKind.video);
        final restored = PickedAssetHandle.fromJson(handle.toJson());
        expect(restored.path, asset.path);
        expect(restored.uri, asset.uri);
        expect(restored.kind, asset.kind);
        expect(restored.mimeType, asset.mimeType);
        expect(restored.width, asset.width);
        expect(restored.height, asset.height);
        expect(restored.fileSize, asset.fileSize);
        expect(restored.fileName, asset.fileName);
        expect(restored.durationMs, asset.durationMs);
        expect(restored.assetId, asset.assetId);
        expect(restored.toString(), contains('a.mp4'));
        expect(
          () => PickedAssetHandle.fromJson({'version': 99, 'uri': 'x'}),
          throwsA(
            isA<MediaPickerException>()
                .having((e) => e.operation, 'operation', 'openHandle')
                .having((e) => e.code, 'code', 'E_INVALID_OPTIONS'),
          ),
        );
        await asset.release();
        await asset.dispose();
        expect(released, 2);
        final plain = _asset('plain.jpg');
        await plain.release();

        final fake = FakeMediaPickerPlatform(
          capabilitiesValue: _allCaps,
          resolvedAsset: _asset('resolved.jpg'),
          cacheInfoValue: const MediaCacheInfo(
            fileCount: 2,
            totalBytes: 10,
            oldest: null,
            newest: null,
          ),
          cachedAssetsValue: [
            CachedAssetInfo(
              uri: 'file:///tmp/x.jpg',
              fileName: 'x.jpg',
              sizeBytes: 10,
              created: DateTime(2026),
              modified: DateTime(2026),
            ),
          ],
          clipboardMedia: BytesMediaSource(Uint8List.fromList([1]), 'jpg'),
        );
        final picker = MediaPicker(platform: fake);
        expect((await picker.openAssetHandle(handle)).fileName, 'resolved.jpg');
        expect((await picker.cacheInfo()).fileCount, 2);
        final listed = await picker.listCachedAssets();
        expect(listed.single.fileName, 'x.jpg');
        expect(listed.single.toString(), contains('x.jpg'));
        expect(await picker.readClipboardMedia(), isA<BytesMediaSource>());
        final imported = await picker.importClipboard();
        expect(imported!.fileName, 'processed.jpg');
        expect(fake.lastProcessedBytes, [1]);
        await picker.releaseAsset(asset);
        expect(released, 3);

        final caps = CachedAssetInfo(
          uri: 'x',
          fileName: 'x',
          sizeBytes: 1,
          created: DateTime(2026, 1, 2),
          modified: DateTime(2026, 1, 2),
        );
        expect(caps, isNot(listed.single));
        expect(caps.toString(), contains('x'));
        const info = MediaCacheInfo(fileCount: 0, totalBytes: 0);
        expect(info, MediaCacheInfo.empty);
        expect(info.toString(), contains('files: 0'));
      },
    );

    test('ClipboardMediaSource imports through processBytes', () async {
      final fake = FakeMediaPickerPlatform(capabilitiesValue: _allCaps);
      final picker = MediaPicker(platform: fake);
      final asset = await picker.importMedia(
        ClipboardMediaSource(
          Uint8List.fromList([7, 8]),
          'png',
          fileName: 'paste.png',
        ),
      );
      expect(asset.fileName, 'processed.png');
      expect(fake.lastProcessedExtension, 'png');
      expect(fake.lastProcessedBytes, [7, 8]);
    });

    test(
      'startPick and startCapture stream events and expose results',
      () async {
        final fake = _ControlledPickPlatform();
        final picker = MediaPicker(platform: fake);
        final op = picker.startPick(const PickMediaOptions(selectionLimit: 2));
        expect(op.isCapture, isFalse);
        expect(op.options, isA<PickMediaOptions>());
        final events = <PickEvent>[];
        final sub = op.events.listen(events.add);
        await Future<void>.delayed(Duration.zero);
        final result = PickResult.picked([
          _asset('one.jpg'),
          _asset('two.jpg'),
        ]);
        fake.pickCompleter!.complete(result);
        expect((await op.result).assets.length, 2);
        await Future<void>.delayed(Duration.zero);
        await sub.cancel();
        expect(events.whereType<PickStarted>(), hasLength(1));
        expect(events.whereType<PickAssetEvent>(), hasLength(2));
        expect(events.whereType<PickFinished>(), hasLength(1));
        expect(op.isCanceled, isFalse);

        final fake2 = _ControlledPickPlatform();
        final picker2 = MediaPicker(platform: fake2);
        final capture = picker2.startCapture(
          CaptureMediaOptions.photo(camera: CameraDevice.front),
        );
        expect(capture.isCapture, isTrue);
        final canceledEvents = <PickEvent>[];
        final sub2 = capture.events.listen(canceledEvents.add);
        await Future<void>.delayed(Duration.zero);
        capture.cancel();
        await expectLater(
          capture.result,
          throwsA(
            isA<MediaPickerException>()
                .having((e) => e.code, 'code', MediaPickerErrorCode.canceled)
                .having((e) => e.operation, 'operation', 'capture'),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        await sub2.cancel();
        expect(canceledEvents.whereType<PickCanceled>(), hasLength(1));
        expect(capture.isCanceled, isTrue);
        // Complete the underlying future so no pending work remains.
        fake2.pickCompleter?.complete(const PickResult.canceled());
      },
    );

    test('ProcessingOperation reports progress and cancels', () async {
      final fake = FakeMediaPickerPlatform(
        capabilitiesValue: _allCaps,
        processedAsset: _asset('done.jpg'),
      );
      final picker = MediaPicker(platform: fake);
      final op = picker.startProcessBytes(
        Uint8List.fromList([1, 2, 3]),
        'jpg',
        const MediaProcessingOptions(maxDimension: 50),
      );
      final progress = <TransferProgress>[];
      final sub = op.progress.listen(progress.add);
      final asset = await op.result;
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(asset.fileName, 'done.jpg');
      expect(op.options.maxDimension, 50);
      expect(op.source, isNull);
      expect(progress.first.completed, 0);
      expect(progress.last.fraction, 1);
      expect(fake.lastProcessingOptions!.maxDimension, 50);

      final pending = _PendingProcessingPlatform();
      final picker2 = MediaPicker(platform: pending);
      final op2 = picker2.startImportMedia(
        BytesMediaSource(Uint8List(1), 'jpg'),
      );
      final progress2 = <TransferProgress>[];
      final sub2 = op2.progress.listen(progress2.add);
      await Future<void>.delayed(Duration.zero);
      op2.cancel();
      await expectLater(
        op2.result,
        throwsA(
          isA<MediaPickerException>()
              .having((e) => e.code, 'code', MediaPickerErrorCode.canceled)
              .having((e) => e.operation, 'operation', 'process'),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await sub2.cancel();
      expect(op2.isCanceled, isTrue);
      expect(progress2, isNotEmpty);
      pending.completer.complete(_asset('late.jpg'));
    });

    test('saveAssetStream reports progress and handles cancellation', () async {
      final payload = Uint8List.fromList(List.generate(100, (i) => i));
      final asset = FakeMediaPickerPlatform.fakeAsset(
        fileName: 'save.jpg',
        bytes: payload,
      );
      final fake = FakeMediaPickerPlatform(capabilitiesValue: _allCaps);
      final picker = MediaPicker(platform: fake);
      final op = picker.saveAssetStream(asset, path: '/tmp/out.jpg');
      final progress = <TransferProgress>[];
      final sub = op.progress.listen(progress.add);
      await op.result;
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(fake.lastSavedPath, '/tmp/out.jpg');
      expect(progress.first.completed, 0);
      expect(progress.last.fraction, 1);
      expect(op.isCanceled, isFalse);

      final canceled = PickCancelToken()..cancel();
      final op2 = picker.saveAssetStream(
        asset,
        path: '/tmp/out.jpg',
        cancelToken: canceled,
      );
      await expectLater(
        op2.result,
        throwsA(
          isA<MediaPickerException>()
              .having((e) => e.code, 'code', MediaPickerErrorCode.canceled)
              .having((e) => e.operation, 'operation', 'saveAsset'),
        ),
      );
      expect(op2.isCanceled, isTrue);

      final op3 = picker.saveAssetStream(
        asset,
        path: '/tmp/out.jpg',
        chunkSize: 0,
      );
      await expectLater(
        op3.result,
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.invalidOptions,
          ),
        ),
      );
    });

    test(
      'pickStream forwards live assets without duplicating final events',
      () async {
        final fake = _ControlledPickPlatform();
        final picker = MediaPicker(platform: fake);
        final events = <PickEvent>[];
        final done = Completer<void>();
        final sub = picker.pickStream().listen(
          events.add,
          onDone: done.complete,
        );
        await Future<void>.delayed(Duration.zero);
        final live = _asset('live.jpg');
        fake.emitPickedAsset(live);
        await Future<void>.delayed(Duration.zero);
        final liveEvents = events.whereType<PickAssetEvent>().toList();
        expect(liveEvents, hasLength(1));
        expect(liveEvents.single.live, isTrue);
        expect(liveEvents.single.asset.fileName, 'live.jpg');
        expect(liveEvents.single.total, 0);
        fake.pickCompleter!.complete(
          PickResult.picked([live, _asset('second.jpg')]),
        );
        await done.future.timeout(const Duration(seconds: 5));
        await sub.cancel();
        final all = events.whereType<PickAssetEvent>().toList();
        expect(all, hasLength(2));
        expect(all.where((e) => e.live), hasLength(1));
        final finalEvent = all.singleWhere((e) => !e.live);
        expect(finalEvent.asset.fileName, 'second.jpg');
        expect(finalEvent.index, 1);
        expect(finalEvent.total, 2);
        expect((events.last as PickFinished).result.assets, hasLength(2));
      },
    );

    test('new top-level helpers route through the default instance', () async {
      final fake = FakeMediaPickerPlatform(
        capabilitiesValue: _allCaps,
        pickResult: PickResult.picked([_asset('a.jpg')]),
        captureResult: PickResult.picked([_asset('c.jpg')]),
        processedAsset: _asset('out.jpg'),
        resolvedAsset: _asset('handle.jpg'),
        cacheInfoValue: const MediaCacheInfo(fileCount: 1, totalBytes: 2),
        cachedAssetsValue: const [],
        clipboardMedia: BytesMediaSource(Uint8List(1), 'jpg'),
      );
      debugSetMediaPickerPlatform(fake);
      addTearDown(() => debugSetMediaPickerPlatform(null));
      final pickOp = startPickMedia();
      expect((await pickOp.result).assets.single.fileName, 'a.jpg');
      final capOp = startCaptureMedia();
      expect((await capOp.result).assets.single.fileName, 'c.jpg');
      expect(
        (await startProcessBytes(Uint8List(1), 'jpg').result).fileName,
        'out.jpg',
      );
      expect(
        (await startImportMedia(BytesMediaSource(Uint8List(1), 'jpg')).result)
            .fileName,
        'out.jpg',
      );
      final imported = await importMediaList([
        BytesMediaSource(Uint8List(1), 'jpg'),
        BytesMediaSource(Uint8List(2), 'jpg'),
      ]);
      expect(imported, hasLength(2));
      final asset = _asset('a.jpg');
      final save = saveAssetStream(asset, path: '/tmp/a.jpg');
      await save.result;
      expect((await openAssetHandle(asset.toHandle())).fileName, 'handle.jpg');
      expect((await cacheInfo()).fileCount, 1);
      expect(await listCachedAssets(), isEmpty);
      await releaseAsset(asset);
      expect((await readClipboardMedia())!.runtimeType, BytesMediaSource);
      expect((await importClipboard())!.fileName, 'out.jpg');
    });
  });
}

class _PendingProcessingPlatform extends FakeMediaPickerPlatform {
  _PendingProcessingPlatform() : super(capabilitiesValue: _allCaps);
  final Completer<PickedAsset> completer = Completer<PickedAsset>();

  @override
  Future<PickedAsset> processBytes(
    Uint8List data,
    String fileExtension,
    MediaProcessingOptions options,
  ) {
    lastProcessedBytes = data;
    lastProcessedExtension = fileExtension;
    lastProcessingOptions = options;
    return completer.future;
  }
}

class _ControlledPickPlatform extends FakeMediaPickerPlatform {
  _ControlledPickPlatform() : super(capabilitiesValue: _allCaps);

  Completer<PickResult>? pickCompleter;

  @override
  Future<PickResult> pickMedia(PickMediaOptions options) {
    lastPickOptions = options;
    pickCompleter = Completer<PickResult>();
    return pickCompleter!.future;
  }

  @override
  Future<PickResult> captureMedia(CaptureMediaOptions options) {
    lastCaptureOptions = options;
    pickCompleter = Completer<PickResult>();
    return pickCompleter!.future;
  }
}

final class _UnknownMediaSource extends MediaSource {
  const _UnknownMediaSource();
}

class _ProgressPickPlatform extends FakeMediaPickerPlatform {
  _ProgressPickPlatform(PickResult result)
    : super(capabilitiesValue: _allCaps, pickResult: result);

  @override
  Future<PickResult> pickMedia(PickMediaOptions options) async {
    lastPickOptions = options;
    emitProgress(const PickProgress(stage: PickStage.opening));
    await Future<void>.delayed(Duration.zero);
    emitProgress(
      const PickProgress(stage: PickStage.processing, completed: 1, total: 2),
    );
    await Future<void>.delayed(Duration.zero);
    emitProgress(
      const PickProgress(stage: PickStage.processing, completed: 2, total: 2),
    );
    await Future<void>.delayed(Duration.zero);
    emitProgress(
      const PickProgress(stage: PickStage.completed, completed: 2, total: 2),
    );
    await Future<void>.delayed(Duration.zero);
    return pickResult;
  }
}
