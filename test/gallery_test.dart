import 'dart:typed_data';

import 'package:nitro_media_picker/gallery.dart';
import 'package:nitro_media_picker/testing.dart';
import 'package:test/test.dart';

const _galleryCaps = MediaPickerCapabilities(
  platform: 'test',
  canPick: true,
  canCapture: true,
  supportsVideo: true,
  supportsMultiSelect: true,
  supportsOrderedSelection: false,
  supportsHeicOutput: true,
  supportsWebpOutput: true,
  supportsVideoThumbnails: true,
  supportsVideoTrimming: true,
  supportsPendingResult: false,
  supportsExif: true,
  supportsExifWrite: true,
  supportsSaveToGallery: true,
  supportsGallery: true,
  supportsAlbums: true,
  supportsGallerySave: true,
  supportsGalleryDelete: true,
  supportsLimitedAccess: true,
);

FakeGalleryMediaPickerPlatform _fake({MediaPickerCapabilities? caps}) =>
    FakeGalleryMediaPickerPlatform(
      base: FakeMediaPickerPlatform(capabilitiesValue: caps ?? _galleryCaps),
    );

void main() {
  group('gallery models', () {
    test('permission values and helpers', () {
      expect(GalleryPermission.notDetermined.canRead, isFalse);
      expect(GalleryPermission.denied.canRead, isFalse);
      expect(GalleryPermission.restricted.canRead, isFalse);
      expect(GalleryPermission.limited.canRead, isTrue);
      expect(GalleryPermission.granted.canRead, isTrue);
      expect(GalleryPermission.fromRaw(0), GalleryPermission.notDetermined);
      expect(GalleryPermission.fromRaw(1), GalleryPermission.denied);
      expect(GalleryPermission.fromRaw(2), GalleryPermission.restricted);
      expect(GalleryPermission.fromRaw(3), GalleryPermission.limited);
      expect(GalleryPermission.fromRaw(4), GalleryPermission.granted);
      expect(GalleryPermission.fromRaw(99), GalleryPermission.notDetermined);
    });

    test('albums and assets value semantics', () {
      const all = GalleryAlbum(name: 'All', assetCount: 3, coverAssetId: 'a1');
      expect(all.isAll, isTrue);
      expect(all.id, isNull);
      expect(all.toString(), contains('all'));
      expect(
        all,
        const GalleryAlbum(name: 'All', assetCount: 3, coverAssetId: 'a1'),
      );
      expect(
        all.hashCode,
        const GalleryAlbum(
          name: 'All',
          assetCount: 3,
          coverAssetId: 'a1',
        ).hashCode,
      );
      const album = GalleryAlbum(
        id: 'album-1',
        name: 'Camera',
        assetCount: 12,
        coverAssetId: 'a1',
      );
      expect(album.isAll, isFalse);
      expect(album.toString(), contains('Camera'));

      final created = DateTime(2026, 12, 24);
      final image = GalleryAsset(
        id: 'a1',
        kind: MediaKind.image,
        fileName: 'a.jpg',
        mimeType: 'image/jpeg',
        width: 200,
        height: 100,
        sizeBytes: 123,
        createdAt: created,
      );
      expect(image.isVideo, isFalse);
      expect(image.duration, Duration.zero);
      expect(image.toString(), contains('a.jpg'));
      expect(
        image,
        GalleryAsset(
          id: 'a1',
          kind: MediaKind.image,
          fileName: 'a.jpg',
          mimeType: 'image/jpeg',
          width: 200,
          height: 100,
          sizeBytes: 123,
          createdAt: created,
        ),
      );
      expect(image.hashCode, image.copyHash());
      final video = const GalleryAsset(
        id: 'v1',
        kind: MediaKind.video,
        durationMs: 2500,
      );
      expect(video.isVideo, isTrue);
      expect(video.duration, const Duration(milliseconds: 2500));
    });

    test('capability flags expose gallery support', () {
      expect(_galleryCaps.supportsGallery, isTrue);
      expect(_galleryCaps.supportsAlbums, isTrue);
      expect(_galleryCaps.supportsGallerySave, isTrue);
      expect(_galleryCaps.supportsGalleryDelete, isTrue);
      expect(_galleryCaps.supportsLimitedAccess, isTrue);
      expect(MediaPickerCapabilities.none.supportsGallery, isFalse);
      const without = MediaPickerCapabilities(
        platform: 'test',
        canPick: true,
        canCapture: false,
        supportsVideo: false,
        supportsMultiSelect: false,
        supportsOrderedSelection: false,
        supportsHeicOutput: false,
        supportsWebpOutput: false,
        supportsVideoThumbnails: false,
        supportsVideoTrimming: false,
        supportsPendingResult: false,
        supportsExif: false,
        supportsExifWrite: false,
        supportsSaveToGallery: false,
      );
      expect(without.supportsGallery, isFalse);
      expect(without, isNot(_galleryCaps));
      expect(_galleryCaps.toString(), contains('supportsGallery: true'));
      expect(_galleryCaps.hashCode, isNot(without.hashCode));
    });
  });

  group('gallery facade gating', () {
    test('unsupported backends throw E_GALLERY_UNAVAILABLE', () async {
      final base = FakeMediaPickerPlatform(
        capabilitiesValue: MediaPickerCapabilities.none,
      );
      final picker = MediaPicker(platform: base);
      Future<void> unavailable(Future<Object?> Function() run) async {
        await expectLater(
          run(),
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

      await unavailable(() => picker.galleryPermission());
      await unavailable(() => picker.galleryAlbums());
      await unavailable(() => picker.galleryAssets());
      await unavailable(() => picker.galleryThumbnail('x'));
      await unavailable(() => picker.galleryFile('x'));
      await unavailable(
        () => picker.gallerySave(Uint8List(1), fileExtension: 'jpg'),
      );
      await unavailable(() => picker.galleryDelete(['x']));
    });

    test(
      'missing per-feature capabilities report unsupported operations',
      () async {
        const capsNoFlags = MediaPickerCapabilities(
          platform: 'test',
          canPick: true,
          canCapture: false,
          supportsVideo: false,
          supportsMultiSelect: false,
          supportsOrderedSelection: false,
          supportsHeicOutput: false,
          supportsWebpOutput: false,
          supportsVideoThumbnails: false,
          supportsVideoTrimming: false,
          supportsPendingResult: false,
          supportsExif: false,
          supportsExifWrite: false,
          supportsSaveToGallery: false,
          supportsGallery: true,
        );
        final fake = _fake(caps: capsNoFlags);
        final picker = MediaPicker(platform: fake);
        await expectLater(
          picker.galleryAlbums(),
          throwsA(
            isA<MediaPickerException>().having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.unsupportedOperation,
            ),
          ),
        );
        await expectLater(
          picker.gallerySave(Uint8List(1), fileExtension: 'jpg'),
          throwsA(
            isA<MediaPickerException>().having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.unsupportedOperation,
            ),
          ),
        );
        await expectLater(
          picker.galleryDelete(['a']),
          throwsA(
            isA<MediaPickerException>().having(
              (e) => e.code,
              'code',
              MediaPickerErrorCode.unsupportedOperation,
            ),
          ),
        );
      },
    );
  });

  group('gallery facade operations', () {
    test('permission delegates and records request flag', () async {
      final fake = _fake();
      fake.galleryPermissionValue = GalleryPermission.limited;
      final picker = MediaPicker(platform: fake);
      expect(await picker.galleryPermission(), GalleryPermission.limited);
      expect(fake.lastGalleryPermissionRequest, isFalse);
      expect(
        await picker.galleryPermission(request: true),
        GalleryPermission.limited,
      );
      expect(fake.lastGalleryPermissionRequest, isTrue);
    });

    test('albums and paginated assets delegate filters', () async {
      final fake = _fake();
      fake.galleryAlbumsValue = const [
        GalleryAlbum(name: 'All', assetCount: 2, coverAssetId: 'a1'),
        GalleryAlbum(
          id: 'b1',
          name: 'Camera',
          assetCount: 1,
          coverAssetId: 'a1',
        ),
      ];
      fake.galleryAssetsValue = [
        const GalleryAsset(id: 'a1', kind: MediaKind.image, fileName: 'a.jpg'),
        const GalleryAsset(id: 'v1', kind: MediaKind.video, fileName: 'v.mp4'),
        const GalleryAsset(id: 'a2', kind: MediaKind.image, fileName: 'b.jpg'),
      ];
      final picker = MediaPicker(platform: fake);
      final albums = await picker.galleryAlbums();
      expect(albums, hasLength(2));
      expect(albums.first.isAll, isTrue);

      final page = await picker.galleryAssets(
        albumId: 'b1',
        offset: 0,
        limit: 1,
        kinds: const [MediaKind.video],
      );
      expect(page.single.id, 'v1');
      expect(fake.lastGalleryAlbumId, 'b1');
      expect(fake.lastGalleryLimit, 1);
      expect(fake.lastGalleryAllowImages, isFalse);
      expect(fake.lastGalleryAllowVideos, isTrue);

      final all = await picker.galleryAssets(albumId: '');
      expect(all.map((a) => a.id), ['a1', 'v1', 'a2']);
      expect(fake.lastGalleryAlbumId, isNull);
      expect(fake.lastGalleryLimit, 60);
      expect(fake.lastGalleryAllowImages, isTrue);
      expect(fake.lastGalleryAllowVideos, isTrue);

      final second = await picker.galleryAssets(offset: 1, limit: 2);
      expect(second.map((a) => a.id), ['v1', 'a2']);
    });

    test('asset query validation rejects bad values', () async {
      final picker = MediaPicker(platform: _fake());
      Future<void> invalid(Future<Object?> Function() run) => expectLater(
        run(),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.invalidOptions,
          ),
        ),
      );
      await invalid(() => picker.galleryAssets(offset: -1));
      await invalid(() => picker.galleryAssets(limit: 0));
      await invalid(() => picker.galleryAssets(kinds: const []));
    });

    test('thumbnail and file delegate with validation and gating', () async {
      final fake = _fake();
      final thumb = FakeMediaPickerPlatform.fakeAsset(fileName: 'thumb.jpg');
      fake.galleryThumbnailValue = thumb;
      final fileAsset = FakeMediaPickerPlatform.fakeAsset(fileName: 'full.jpg');
      fake.galleryFileValue = fileAsset;
      final picker = MediaPicker(platform: fake);

      expect(
        await picker.galleryThumbnail('a1', maxDimension: 128, quality: 0.6),
        same(thumb),
      );
      expect(fake.lastGalleryThumbnailAssetId, 'a1');
      expect(fake.lastGalleryThumbnailMaxDimension, 128);
      expect(fake.lastGalleryThumbnailQuality, 0.6);

      expect(
        await picker.galleryFile(
          'a1',
          const MediaProcessingOptions(maxDimension: 100),
        ),
        same(fileAsset),
      );
      expect(fake.lastGalleryFileAssetId, 'a1');
      expect(fake.lastGalleryFileOptions!.maxDimension, 100);

      Future<void> invalid(Future<Object?> Function() run) => expectLater(
        run(),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.invalidOptions,
          ),
        ),
      );
      await invalid(() => picker.galleryThumbnail(''));
      await invalid(() => picker.galleryThumbnail('a', maxDimension: 0));
      await invalid(() => picker.galleryThumbnail('a', quality: 1.5));
      await invalid(() => picker.galleryFile(''));
      await invalid(
        () => picker.galleryFile(
          'a',
          const MediaProcessingOptions(maxDimension: 0),
        ),
      );
    });

    test('galleryFile rejects trimming where unsupported', () async {
      const caps = MediaPickerCapabilities(
        platform: 'test',
        canPick: true,
        canCapture: false,
        supportsVideo: false,
        supportsMultiSelect: false,
        supportsOrderedSelection: false,
        supportsHeicOutput: false,
        supportsWebpOutput: false,
        supportsVideoThumbnails: false,
        supportsVideoTrimming: false,
        supportsPendingResult: false,
        supportsExif: false,
        supportsExifWrite: false,
        supportsSaveToGallery: false,
        supportsGallery: true,
      );
      final picker = MediaPicker(platform: _fake(caps: caps));
      await expectLater(
        picker.galleryFile(
          'v1',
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
      await expectLater(
        picker.galleryFile(
          'a1',
          const MediaProcessingOptions(format: OutputFormat.heic),
        ),
        throwsA(
          isA<MediaPickerException>()
              .having(
                (e) => e.code,
                'code',
                MediaPickerErrorCode.unsupportedFormat,
              )
              .having((e) => e.operation, 'operation', 'gallery'),
        ),
      );
    });

    test('gallerySave handles PickedAsset and bytes', () async {
      final fake = _fake();
      fake.gallerySavedId = 'new-id';
      final picker = MediaPicker(platform: fake);

      final asset = FakeMediaPickerPlatform.fakeAsset(
        fileName: 'photo.png',
        mimeType: 'image/png',
        bytes: Uint8List.fromList([1, 2, 3]),
      );
      expect(
        await picker.gallerySave(asset, albumName: '  My Album  '),
        'new-id',
      );
      expect(fake.lastGallerySavedBytes, [1, 2, 3]);
      expect(fake.lastGallerySavedExtension, 'png');
      expect(fake.lastGallerySavedFileName, 'photo.png');
      expect(fake.lastGallerySavedAlbumName, 'My Album');

      expect(
        await picker.gallerySave(
          Uint8List.fromList([4, 5]),
          fileName: 'clip.mp4',
          fileExtension: '.mp4',
        ),
        'new-id',
      );
      expect(fake.lastGallerySavedExtension, 'mp4');
      expect(fake.lastGallerySavedFileName, 'clip.mp4');
      expect(fake.lastGallerySavedAlbumName, isNull);
      expect(fake.lastGallerySavedBytes, [4, 5]);

      expect(
        await picker.gallerySave(Uint8List.fromList([6]), fileName: 'raw.jpg'),
        'new-id',
      );
      expect(fake.lastGallerySavedExtension, 'jpg');
      expect(fake.lastGallerySavedFileName, 'raw.jpg');

      expect(
        await picker.gallerySave(Uint8List.fromList([7]), fileExtension: 'png'),
        'new-id',
      );
      expect(fake.lastGallerySavedFileName, 'media.png');

      Future<void> invalid(Future<Object?> Function() run) => expectLater(
        run(),
        throwsA(
          isA<MediaPickerException>().having(
            (e) => e.code,
            'code',
            MediaPickerErrorCode.invalidOptions,
          ),
        ),
      );
      await invalid(() => picker.gallerySave('not bytes'));
      await invalid(
        () => picker.gallerySave(Uint8List(0), fileExtension: 'jpg'),
      );
      await invalid(() => picker.gallerySave(Uint8List(1)));
    });

    test('galleryDelete returns removed ids and handles empty lists', () async {
      final fake = _fake();
      fake.galleryDeleteResult = const ['b', 'c'];
      final picker = MediaPicker(platform: fake);
      expect(await picker.galleryDelete(const []), isEmpty);
      expect(fake.lastGalleryDeleteIds, isNull);
      expect(await picker.galleryDelete(['a', 'b', 'c']), ['b', 'c']);
      expect(fake.lastGalleryDeleteIds, ['a', 'b', 'c']);
      expect(await picker.galleryDelete(['']), isEmpty);
    });

    test('top-level functions route through the default instance', () async {
      final fake = _fake();
      fake.galleryPermissionValue = GalleryPermission.granted;
      fake.galleryAlbumsValue = const [
        GalleryAlbum(name: 'All', assetCount: 1, coverAssetId: 'a1'),
      ];
      fake.galleryAssetsValue = const [
        GalleryAsset(id: 'a1', kind: MediaKind.image, fileName: 'a.jpg'),
      ];
      fake.gallerySavedId = 'saved-top';
      fake.galleryDeleteResult = const ['a1'];
      debugSetMediaPickerPlatform(fake);
      addTearDown(() => debugSetMediaPickerPlatform(null));

      expect(await galleryPermission(request: true), GalleryPermission.granted);
      expect((await galleryAlbums()).single.name, 'All');
      expect((await galleryAssets(limit: 10)).single.id, 'a1');
      expect(
        (await galleryThumbnail('a1', maxDimension: 64)).fileName,
        'thumb.jpg',
      );
      expect((await galleryFile('a1')).fileName, 'gallery.jpg');
      expect(
        await gallerySave(Uint8List(1), fileExtension: 'png'),
        'saved-top',
      );
      expect(await galleryDelete(['a1']), ['a1']);
    });
  });
}

extension on GalleryAsset {
  int copyHash() => Object.hash(
    id,
    kind,
    fileName,
    mimeType,
    width,
    height,
    durationMs,
    sizeBytes,
    createdAt,
  );
}
