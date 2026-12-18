import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nitro_media_picker/nitro_media_picker.dart';

void main() {
  group('validatePickOptions', () {
    test('accepts and normalises defaults', () {
      final o = validatePickOptions(const PickMediaOptions());
      expect(o.mediaKinds, [MediaKind.image]);
      expect(o.selectionLimit, 1);
      expect(o.orderedSelection, isFalse);
      expect(o.maxWidth, 0);
      expect(o.maxHeight, 0);
      expect(o.quality, 0.8);
      expect(o.format, OutputFormat.original);
      expect(o.includeExif, isFalse);
    });

    test('deduplicates media kinds while keeping order', () {
      final o = validatePickOptions(const PickMediaOptions(
        mediaKinds: [
          MediaKind.video,
          MediaKind.image,
          MediaKind.video,
          MediaKind.image,
        ],
        selectionLimit: 0,
        orderedSelection: true,
        maxWidth: 1920,
        maxHeight: 1080,
        quality: 0.5,
        format: OutputFormat.png,
        includeExif: true,
      ));
      expect(o.mediaKinds, [MediaKind.video, MediaKind.image]);
      expect(o.selectionLimit, 0);
      expect(o.orderedSelection, isTrue);
      expect(o.maxWidth, 1920);
      expect(o.maxHeight, 1080);
      expect(o.quality, 0.5);
      expect(o.format, OutputFormat.png);
      expect(o.includeExif, isTrue);
    });

    test('rejects out-of-range values with E_INVALID_OPTIONS', () {
      final invalid = <PickMediaOptions>[
        const PickMediaOptions(mediaKinds: []),
        const PickMediaOptions(selectionLimit: -1),
        const PickMediaOptions(maxWidth: -1),
        const PickMediaOptions(maxHeight: -1),
        const PickMediaOptions(quality: -0.01),
        const PickMediaOptions(quality: 1.01),
        const PickMediaOptions(quality: double.nan),
        const PickMediaOptions(quality: double.infinity),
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
        validatePickOptions(
            const PickMediaOptions(quality: 0, selectionLimit: 0)),
        isA<PickMediaOptions>(),
      );
      expect(validatePickOptions(const PickMediaOptions(quality: 1)),
          isA<PickMediaOptions>());
    });
  });

  group('validateCaptureOptions', () {
    test('accepts defaults', () {
      final o = validateCaptureOptions(const CaptureMediaOptions());
      expect(o.kind, MediaKind.image);
      expect(o.camera, CameraDevice.back);
      expect(o.maxDuration, 0);
      expect(o.quality, 0.8);
      expect(o.format, OutputFormat.original);
      expect(o.includeExif, isFalse);
    });

    test('rejects invalid values', () {
      final invalid = <CaptureMediaOptions>[
        const CaptureMediaOptions(maxDuration: -1),
        const CaptureMediaOptions(maxWidth: -1),
        const CaptureMediaOptions(maxHeight: -1),
        const CaptureMediaOptions(quality: -1),
        const CaptureMediaOptions(quality: 2),
        const CaptureMediaOptions(quality: double.nan),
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
  });

  group('models', () {
    test('PickResult models cancellation and picks', () {
      const canceled = PickResult.canceled();
      expect(canceled.canceled, isTrue);
      expect(canceled.assets, isEmpty);
      expect(canceled.hasResult, isFalse);

      final asset = PickedAsset(
        path: '/tmp/a.jpg',
        uri: 'file:///tmp/a.jpg',
        kind: MediaKind.image,
        mimeType: 'image/jpeg',
        width: 100,
        height: 50,
        fileSize: 1234,
        fileName: 'a.jpg',
        durationMs: 0,
      );
      final picked = PickResult.picked([asset]);
      expect(picked.canceled, isFalse);
      expect(picked.hasResult, isTrue);
      expect(picked.assets.single, same(asset));
      expect(asset.duration, Duration.zero);
      expect(asset.toString(), contains('a.jpg'));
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
      expect(MediaKind.parse('video'), MediaKind.video);
      expect(MediaKind.parse('anything'), MediaKind.image);
      expect(OutputFormat.parse('png'), OutputFormat.png);
      expect(OutputFormat.parse('bogus'), OutputFormat.original);
      expect(CameraDevice.parse('front'), CameraDevice.front);
      expect(CameraDevice.parse('other'), CameraDevice.back);
    });

    test('MediaPickerException formats its code', () {
      const e = MediaPickerException(MediaPickerErrorCode.busy, 'busy now');
      expect(e.toString(), contains('E_BUSY'));
      expect(e.toString(), contains('busy now'));
    });

    test('processEncodedImage validates options before decoding', () async {
      try {
        await processEncodedImage(
          Uint8List(0),
          'png',
          const PickMediaOptions(quality: 2),
        );
        fail('expected MediaPickerException');
      } on MediaPickerException catch (e) {
        expect(e.code, MediaPickerErrorCode.invalidOptions);
      }
    });
  });
}
