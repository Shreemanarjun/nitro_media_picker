import 'dart:async';
import 'dart:typed_data';

import 'backend_native.dart'
    if (dart.library.js_interop) 'backend_web.dart'
    as backend;
import 'models.dart';
import 'platform.dart';

export 'models.dart';
export 'platform.dart' show MediaPickerPlatform;

/// The media picker facade.
///
/// Use [MediaPicker.instance] (or the top-level functions in
/// `package:nitro_media_picker/nitro_media_picker.dart`) for the real platform
/// backend, or construct `MediaPicker(platform: ...)` with your own
/// [MediaPickerPlatform] for tests.
class MediaPicker {
  MediaPicker({MediaPickerPlatform? platform})
    : _platform = platform ?? backend.createPlatform();

  /// Shared instance used by the top-level functions.
  static final MediaPicker instance = MediaPicker();

  MediaPickerPlatform _platform;
  MediaPickerCapabilities? _capabilities;
  Stream<PickProgress>? _progress;

  /// The active backend.
  MediaPickerPlatform get platform => _platform;

  /// What this platform can actually do. Cached after the first call. Use
  /// [refreshCapabilities] to query the backend again.
  Future<MediaPickerCapabilities> get capabilities async =>
      _capabilities ??= await _platform.capabilities();

  /// Invalidates the cached capabilities and queries the backend again.
  Future<MediaPickerCapabilities> refreshCapabilities() {
    _capabilities = null;
    return capabilities;
  }

  /// Swaps the backend. Pass `null` to restore the real platform backend.
  /// Intended for tests.
  void debugSetPlatform(MediaPickerPlatform? platform) {
    _platform = platform ?? backend.createPlatform();
    _capabilities = null;
    _progress = null;
  }

  /// Progress events for the current or last pick or capture: opening,
  /// per-item processing counts, completion, cancellation, and failure.
  Stream<PickProgress> get progress => _progress ??= _platform.progress;

  /// Opens the system photo picker.
  ///
  /// Resolves with [PickResult.canceled] when the user closes it without
  /// picking. Throws [MediaPickerException] on failure, for example `E_BUSY`
  /// while another picker from this package is already open, or
  /// `E_UNSUPPORTED_FORMAT` when a format the platform cannot write is
  /// requested (see [MediaPickerCapabilities]).
  Future<PickResult> pick([
    PickMediaOptions options = const PickMediaOptions(),
  ]) => _tagged(MediaPickerErrorOperation.pick, () => _pick(options, null));

  /// Like [pick], but [cancelToken] can cancel the Dart-side wait.
  ///
  /// Cancellation throws `E_CANCELED`. The native side is asked to dismiss the
  /// dialog on Android, iOS, and macOS. The dialog stays open on Windows,
  /// Linux, and Web. See [PickCancelToken].
  Future<PickResult> pickWithCancel(
    PickMediaOptions options,
    PickCancelToken cancelToken,
  ) => _tagged(
    MediaPickerErrorOperation.pick,
    () => _pick(options, cancelToken),
  );

  /// Starts a pick immediately and returns a [PickOperation] with its event
  /// stream, result future, and cancel token.
  ///
  /// Unlike [pickStream], the operation starts without waiting for a listener
  /// on its broadcast [PickOperation.events] stream.
  PickOperation startPick([
    PickMediaOptions options = const PickMediaOptions(),
  ]) {
    final token = PickCancelToken();
    return _startPickOperation(
      options: options,
      cancelToken: token,
      isCapture: false,
    );
  }

  Future<PickResult> _pick(
    PickMediaOptions options,
    PickCancelToken? cancelToken,
  ) async {
    final validated = validatePickOptions(options);
    _throwIfCanceled(cancelToken);
    final caps = await capabilities;
    if (!caps.canPick) {
      throw MediaPickerException(
        MediaPickerErrorCode.unsupportedOperation,
        'Picking media is not supported on ${caps.platform}',
      );
    }
    _requireFormat(caps, validated.processing.format);
    _requireVideoTrimming(caps, validated.processing);
    _throwIfCanceled(cancelToken);
    return _withCancel(_platform.pickMedia(validated), cancelToken);
  }

  /// Opens the camera UI (or camera app on Android) for one photo or video.
  ///
  /// On web this uses a file input with the `capture` attribute, which opens
  /// the camera on mobile browsers and the file chooser on desktop browsers.
  /// Throws `E_UNSUPPORTED_OPERATION` when
  /// [MediaPickerCapabilities.canCapture] is false.
  Future<PickResult> capture([
    CaptureMediaOptions options = const CaptureMediaOptions(),
  ]) =>
      _tagged(MediaPickerErrorOperation.capture, () => _capture(options, null));

  /// Like [capture], but [cancelToken] can cancel the Dart-side wait.
  ///
  /// Cancellation throws `E_CANCELED`. The native side is asked to dismiss the
  /// camera UI on Android, iOS, and macOS. The UI stays open on Windows, Linux,
  /// and Web. See [PickCancelToken].
  Future<PickResult> captureWithCancel(
    CaptureMediaOptions options,
    PickCancelToken cancelToken,
  ) => _tagged(
    MediaPickerErrorOperation.capture,
    () => _capture(options, cancelToken),
  );

  /// Starts a capture immediately and returns a [PickOperation] with its event
  /// stream, result future, and cancel token.
  PickOperation startCapture([
    CaptureMediaOptions options = const CaptureMediaOptions(),
  ]) {
    final token = PickCancelToken();
    return _startPickOperation(
      options: options,
      cancelToken: token,
      isCapture: true,
    );
  }

  Future<PickResult> _capture(
    CaptureMediaOptions options,
    PickCancelToken? cancelToken,
  ) async {
    final validated = validateCaptureOptions(options);
    _throwIfCanceled(cancelToken);
    final caps = await capabilities;
    if (!caps.canCapture) {
      throw MediaPickerException(
        MediaPickerErrorCode.unsupportedOperation,
        'Camera capture is not supported on ${caps.platform}',
      );
    }
    if (validated.kind == MediaKind.video && !caps.supportsVideo) {
      throw MediaPickerException(
        MediaPickerErrorCode.unsupportedMedia,
        'Video capture is not supported on ${caps.platform}',
      );
    }
    // A video capture's `maxDuration` is both the camera-app hint and the
    // enforced output limit: promote it into processing.maxVideoDuration so
    // platforms that support trimming cut videos whose camera app ignored
    // the hint, and platforms without trimming reject it instead of silently
    // returning an over-long clip.
    var effective = validated;
    if (validated.kind == MediaKind.video &&
        validated.maxDuration != null &&
        validated.processing.maxVideoDuration == null) {
      effective = validated.copyWith(
        processing: validated.processing.copyWith(
          maxVideoDuration: validated.maxDuration,
        ),
      );
    }
    _requireFormat(caps, effective.processing.format);
    _requireVideoTrimming(caps, effective.processing);
    _throwIfCanceled(cancelToken);
    return _withCancel(_platform.captureMedia(effective), cancelToken);
  }

  /// A pick or capture that survived the Android app process being killed while
  /// the picker or camera was open.
  ///
  /// Call once when the app starts. Non-blocking by default. Returns:
  /// * `null` when there is no pending pick, or when [timeout] expires while
  ///   the picker is still open in another process (call again later);
  /// * `PickResult.canceled()` when the user canceled that pick;
  /// * `PickResult.picked(...)` when it produced assets, consuming the result.
  ///
  /// Always `null` on iOS, macOS, Windows, Linux, and Web.
  Future<PickResult?> getPendingResult({
    Duration timeout = Duration.zero,
  }) async {
    final caps = await capabilities;
    if (!caps.supportsPendingResult) return null;
    if (!_platform.hasPendingPick) return null;
    return _platform.takePendingResult(timeout);
  }

  /// Deletes every file this package wrote to its cache folder and returns the
  /// number of files removed. On web, revokes every object URL it created.
  ///
  /// Assets already handed out stop being valid: cached files are deleted,
  /// web object URLs stop resolving.
  Future<int> clearCache() =>
      _tagged(MediaPickerErrorOperation.cache, () => _platform.clearCache());

  /// Removes cached files older than [maxAge] and then the oldest remaining
  /// files until the cache is at most [maxBytes] bytes.
  ///
  /// Pass [maxAge], [maxBytes], or both. At least one is required.
  /// `maxBytes: 0` removes every cached file, like [clearCache], and counts the
  /// reclaimed bytes. On Web, both limits apply to the object URLs this package
  /// created.
  Future<CachePruneResult> pruneCache({Duration? maxAge, int? maxBytes}) async {
    if (maxAge == null && maxBytes == null) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'pruneCache needs maxAge, maxBytes, or both',
      );
    }
    if (maxAge != null && maxAge <= Duration.zero) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'maxAge must be positive',
      );
    }
    if (maxBytes != null && maxBytes < 0) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'maxBytes must be zero or more',
      );
    }
    return _tagged(
      MediaPickerErrorOperation.cache,
      () => _platform.pruneCache(maxAge: maxAge, maxBytes: maxBytes),
    );
  }

  /// Deletes one asset written by this package. Deleting twice is a no-op.
  Future<void> deleteAsset(PickedAsset asset) => _tagged(
    MediaPickerErrorOperation.release,
    () => _platform.deleteAsset(asset),
  );

  /// Explicitly releases [asset] through its backend release hook, or through
  /// the platform's [AssetReleaser] when the asset has none. Safe to call more
  /// than once.
  Future<void> releaseAsset(PickedAsset asset) =>
      _tagged(MediaPickerErrorOperation.release, () async {
        await asset.release();
        final platform = _platform;
        if (platform is AssetReleaser) {
          await (platform as AssetReleaser).releaseAsset(asset);
        }
      });

  /// Copies [asset] into the system gallery or photo library.
  ///
  /// Android only (`supportsSaveToGallery`): inserts into `MediaStore` Pictures
  /// or Videos and needs no storage permission on Android 10 and later. Other
  /// platforms throw `E_UNSUPPORTED_OPERATION`.
  Future<bool> saveToGallery(PickedAsset asset) async {
    final caps = await capabilities;
    if (!caps.supportsSaveToGallery) {
      throw MediaPickerException(
        MediaPickerErrorCode.unsupportedOperation,
        'Saving to the gallery is not supported on ${caps.platform}',
      );
    }
    return _tagged(
      MediaPickerErrorOperation.saveToGallery,
      () => _platform.saveToGallery(asset),
    );
  }

  /// Dismisses the picker or camera opened by this package in this process.
  ///
  /// Works on Android, iOS, and macOS. Returns false when no picker is active or
  /// the platform cannot close system dialogs. Windows, Linux, and Web return
  /// false.
  Future<bool> cancelActivePicker() => _platform.cancelActivePicker();

  /// Saves a copy of [asset].
  ///
  /// Native platforms copy the cache file to the required [path] and create
  /// parent directories. On Web, [path] is ignored and the browser downloads
  /// the asset under [PickedAsset.fileName]. The original cached asset is
  /// untouched.
  Future<void> saveAsset(PickedAsset asset, {String? path}) => _tagged(
    MediaPickerErrorOperation.saveAsset,
    () => _platform.saveAsset(asset, path: path),
  );

  /// Saves a copy of [asset] with chunked byte progress and Dart-side
  /// cancellation.
  ///
  /// Native platforms stream through [PickedAsset.openRead] into a temporary
  /// file and rename it into place. Web reports progress around the browser
  /// download anchor. Cancellation throws `E_CANCELED` and leaves no partial
  /// destination file on native platforms.
  SaveOperation saveAssetStream(
    PickedAsset asset, {
    String? path,
    int chunkSize = PickedAsset.defaultChunkSize,
    PickCancelToken? cancelToken,
  }) {
    final token = cancelToken ?? PickCancelToken();
    final controller = StreamController<TransferProgress>.broadcast();
    final completer = Completer<void>();

    Future<void> run() async {
      try {
        if (token.isCanceled) {
          throw const MediaPickerException(
            MediaPickerErrorCode.canceled,
            'The save was canceled before it started',
            operation: MediaPickerErrorOperation.saveAsset,
          );
        }
        if (chunkSize <= 0) {
          throw const MediaPickerException(
            MediaPickerErrorCode.invalidOptions,
            'chunkSize must be greater than zero',
            operation: MediaPickerErrorOperation.saveAsset,
          );
        }
        if (token.isCanceled) {
          throw const MediaPickerException(
            MediaPickerErrorCode.canceled,
            'The save was canceled',
            operation: MediaPickerErrorOperation.saveAsset,
          );
        }
        final platform = _platform;
        if (platform is StreamingAssetSaver) {
          await (platform as StreamingAssetSaver).saveAssetStream(
            asset,
            path: path,
            chunkSize: chunkSize,
            onProgress: (completed, total) {
              if (!controller.isClosed) {
                controller.add(
                  TransferProgress(completed: completed, total: total),
                );
              }
            },
            cancelToken: token,
          );
        } else {
          if (!controller.isClosed) {
            controller.add(
              TransferProgress(completed: 0, total: asset.fileSize),
            );
          }
          await platform.saveAsset(asset, path: path);
          if (token.isCanceled) {
            throw const MediaPickerException(
              MediaPickerErrorCode.canceled,
              'The save was canceled',
              operation: MediaPickerErrorOperation.saveAsset,
            );
          }
          if (!controller.isClosed) {
            controller.add(
              TransferProgress(
                completed: asset.fileSize,
                total: asset.fileSize,
              ),
            );
          }
        }
        if (!completer.isCompleted) completer.complete();
      } on MediaPickerException catch (e) {
        if (!completer.isCompleted) {
          completer.completeError(
            e.withOperation(MediaPickerErrorOperation.saveAsset),
          );
        }
      } catch (e, st) {
        if (!completer.isCompleted) completer.completeError(e, st);
      } finally {
        if (!controller.isClosed) await controller.close();
      }
    }

    Future.microtask(run);
    return SaveOperation.internal(
      asset: asset,
      progress: controller.stream,
      result: completer.future,
      cancelToken: token,
    );
  }

  /// Runs a copy of the image file at [path] through the same processing
  /// pipeline as a picked image. The original file is never modified.
  ///
  /// Native only. Web has no filesystem and throws `E_UNSUPPORTED_OPERATION`.
  /// Use [processBytes] or [processUri] on Web.
  Future<PickedAsset> processFile(
    String path, [
    MediaProcessingOptions options = MediaProcessingOptions.none,
  ]) => _tagged(MediaPickerErrorOperation.process, () async {
    final validated = validateProcessingOptions(options);
    final caps = await capabilities;
    _requireFormat(caps, validated.format);
    _requireVideoTrimming(caps, validated);
    return _platform.processFile(path, validated);
  });

  /// Starts [processFile] immediately and returns a [ProcessingOperation] with
  /// progress, result, and Dart-side cancellation.
  ProcessingOperation startProcessFile(
    String path, [
    MediaProcessingOptions options = MediaProcessingOptions.none,
  ]) =>
      _startProcessing(options: options, run: () => processFile(path, options));

  /// Runs the resource at [uri] through the same processing pipeline as a
  /// picked image or video.
  ///
  /// Native platforms accept `file://` URIs and bare paths. Web fetches the URL.
  /// Blob URLs and HTTP or HTTPS URLs with CORS work.
  Future<PickedAsset> processUri(
    String uri, [
    MediaProcessingOptions options = MediaProcessingOptions.none,
  ]) => _tagged(MediaPickerErrorOperation.process, () async {
    final validated = validateProcessingOptions(options);
    final caps = await capabilities;
    _requireFormat(caps, validated.format);
    _requireVideoTrimming(caps, validated);
    return _platform.processUri(uri, validated);
  });

  /// Starts [processUri] immediately as a [ProcessingOperation].
  ProcessingOperation startProcessUri(
    String uri, [
    MediaProcessingOptions options = MediaProcessingOptions.none,
  ]) => _startProcessing(options: options, run: () => processUri(uri, options));

  /// Runs encoded image [data] through the same pipeline as a picked image.
  /// Pass the format in [fileExtension], for example `jpg` or `png`.
  Future<PickedAsset> processBytes(
    Uint8List data,
    String fileExtension, [
    MediaProcessingOptions options = MediaProcessingOptions.none,
  ]) => _tagged(MediaPickerErrorOperation.process, () async {
    final validated = validateProcessingOptions(options);
    final caps = await capabilities;
    _requireFormat(caps, validated.format);
    return _platform.processBytes(data, fileExtension, validated);
  });

  /// Starts [processBytes] immediately as a [ProcessingOperation].
  ProcessingOperation startProcessBytes(
    Uint8List data,
    String fileExtension, [
    MediaProcessingOptions options = MediaProcessingOptions.none,
  ]) => _startProcessing(
    options: options,
    run: () => processBytes(data, fileExtension, options),
  );

  /// Imports media from [source] through the same processing pipeline.
  ///
  /// [PathMediaSource] uses [processFile] on native platforms.
  /// [UriMediaSource] uses [processUri] on every platform. [BytesMediaSource]
  /// and [ClipboardMediaSource] use [processBytes] on every platform. Web
  /// accepts `WebFileMediaSource` and `WebBlobMediaSource` from
  /// `package:nitro_media_picker/web.dart` without loading the file bytes into
  /// Dart first. Unknown source types throw `E_UNSUPPORTED_OPERATION` when the
  /// active platform does not implement [MediaSourceProcessor].
  Future<PickedAsset> importMedia(
    MediaSource source, [
    MediaProcessingOptions options = MediaProcessingOptions.none,
  ]) => _tagged(MediaPickerErrorOperation.importMedia, () async {
    final validated = validateProcessingOptions(options);
    final caps = await capabilities;
    _requireFormat(caps, validated.format);
    _requireVideoTrimming(caps, validated);
    if (source is PathMediaSource) {
      return _platform.processFile(source.path, validated);
    }
    if (source is UriMediaSource) {
      return _platform.processUri(source.uri, validated);
    }
    if (source is BytesMediaSource) {
      return _platform.processBytes(
        source.bytes,
        source.fileExtension,
        validated,
      );
    }
    if (source is ClipboardMediaSource) {
      return _platform.processBytes(
        source.bytes,
        source.fileExtension,
        validated,
      );
    }
    final platform = _platform;
    if (platform is MediaSourceProcessor) {
      final processor = platform as MediaSourceProcessor;
      return processor.processMediaSource(source, validated);
    }
    throw MediaPickerException(
      MediaPickerErrorCode.unsupportedOperation,
      'This media source is not supported on ${caps.platform}',
      details: {'source': source.runtimeType.toString()},
    );
  });

  /// Starts [importMedia] immediately as a [ProcessingOperation].
  ProcessingOperation startImportMedia(
    MediaSource source, [
    MediaProcessingOptions options = MediaProcessingOptions.none,
  ]) => _startProcessing(
    source: source,
    options: options,
    run: () => importMedia(source, options),
  );

  /// Imports several sources in order. Used for multi-file drops.
  Future<List<PickedAsset>> importMediaList(
    List<MediaSource> sources, [
    MediaProcessingOptions options = MediaProcessingOptions.none,
  ]) => _tagged(MediaPickerErrorOperation.importMedia, () async {
    final out = <PickedAsset>[];
    for (final source in sources) {
      out.add(await importMedia(source, options));
    }
    return List.unmodifiable(out);
  });

  /// Reads a media source from the system clipboard where the backend supports
  /// it, or returns `null` when the clipboard has no media.
  ///
  /// Web implements this through the browser Clipboard API, which requires a
  /// secure context and a user gesture. Native platforms throw
  /// `E_UNSUPPORTED_OPERATION`; pass clipboard bytes with
  /// [ClipboardMediaSource] instead.
  Future<MediaSource?> readClipboardMedia({
    String? fileName,
    MediaKind? kind,
  }) => _tagged(MediaPickerErrorOperation.clipboard, () async {
    final platform = _platform;
    if (platform is MediaClipboardReader) {
      return (platform as MediaClipboardReader).readClipboardMedia(
        fileName: fileName,
        kind: kind,
      );
    }
    throw MediaPickerException(
      MediaPickerErrorCode.unsupportedOperation,
      'Reading media from the system clipboard is not supported on this platform',
    );
  });

  /// Reads the clipboard with [readClipboardMedia] and imports the first media
  /// item, or returns `null` when the clipboard has no media.
  Future<PickedAsset?> importClipboard([
    MediaProcessingOptions options = MediaProcessingOptions.none,
    String? fileName,
    MediaKind? kind,
  ]) => _tagged(MediaPickerErrorOperation.clipboard, () async {
    final source = await readClipboardMedia(fileName: fileName, kind: kind);
    if (source == null) return null;
    return importMedia(source, options);
  });

  /// Re-opens an asset from a serialized [PickedAssetHandle].
  ///
  /// Native platforms rebuild readers for the cached file at
  /// [PickedAssetHandle.path]. Web resolves the tracked `blob:` URL while it
  /// is still cached. Missing or released assets throw `E_PROCESSING_FAILED`.
  Future<PickedAsset> openAssetHandle(PickedAssetHandle handle) =>
      _tagged(MediaPickerErrorOperation.openHandle, () async {
        final platform = _platform;
        if (platform is AssetHandleResolver) {
          return (platform as AssetHandleResolver).openAssetHandle(handle);
        }
        throw MediaPickerException(
          MediaPickerErrorCode.unsupportedOperation,
          'Opening serialized asset handles is not supported on this platform',
        );
      });

  /// Returns a summary of files currently in the package cache.
  Future<MediaCacheInfo> cacheInfo() =>
      _tagged(MediaPickerErrorOperation.cache, () async {
        final platform = _platform;
        if (platform is CacheInspector) {
          return (platform as CacheInspector).cacheInfo();
        }
        throw MediaPickerException(
          MediaPickerErrorCode.unsupportedOperation,
          'Cache inspection is not supported by this backend',
        );
      });

  /// Lists every file currently tracked in the package cache, oldest first.
  Future<List<CachedAssetInfo>> listCachedAssets() =>
      _tagged(MediaPickerErrorOperation.cache, () async {
        final platform = _platform;
        if (platform is CacheInspector) {
          return (platform as CacheInspector).listCachedAssets();
        }
        throw MediaPickerException(
          MediaPickerErrorCode.unsupportedOperation,
          'Cache inspection is not supported by this backend',
        );
      });

  /// Opens the picker and emits typed [PickEvent]s until the operation ends.
  ///
  /// The stream emits [PickStarted], forwards platform progress as
  /// [PickProgressEvent], emits one [PickAssetEvent] per picked asset in order,
  /// then [PickFinished]. Cancellation through [cancelToken] or canceling the
  /// stream subscription emits [PickCanceled] and asks the platform to dismiss
  /// the picker. Errors emit [PickFailed] and close the stream.
  Stream<PickEvent> pickStream({
    PickMediaOptions options = const PickMediaOptions(),
    PickCancelToken? cancelToken,
  }) {
    final effectiveToken = cancelToken ?? PickCancelToken();
    late final StreamController<PickEvent> controller;
    StreamSubscription<PickProgress>? progressSub;
    StreamSubscription<PickedAsset>? liveSub;
    var finished = false;
    void emit(PickEvent event) {
      if (!controller.isClosed) controller.add(event);
    }

    Future<void> run() async {
      try {
        emit(PickStarted(options));
        progressSub = progress.listen((p) => emit(PickProgressEvent(p)));
        Set<String> liveEmitted = const <String>{};
        if (_platform is PickedAssetStreamer) {
          final live = _trackLiveAssets(
            (asset, index) => emit(PickAssetEvent(asset, index, 0, live: true)),
          );
          liveSub = live.subscription;
          liveEmitted = live.emitted;
        }
        final result = await pickWithCancel(options, effectiveToken);
        if (result.canceled) {
          emit(PickFinished(result));
          return;
        }
        final total = result.assets.length;
        for (var i = 0; i < total; i++) {
          final asset = result.assets[i];
          if (liveEmitted.contains(asset.uri)) continue;
          emit(PickAssetEvent(asset, i, total));
        }
        emit(PickFinished(result));
      } on MediaPickerException catch (e, st) {
        if (e.code == MediaPickerErrorCode.canceled) {
          emit(const PickCanceled());
        } else {
          emit(PickFailed(e, st));
        }
      } catch (e, st) {
        emit(PickFailed(e, st));
      } finally {
        finished = true;
        await progressSub?.cancel();
        await liveSub?.cancel();
        await controller.close();
      }
    }

    controller = StreamController<PickEvent>(
      onListen: () => unawaited(run()),
      onCancel: () async {
        if (!finished) effectiveToken.cancel();
        await progressSub?.cancel();
        await liveSub?.cancel();
      },
    );
    return controller.stream;
  }

  ({StreamSubscription<PickedAsset>? subscription, Set<String> emitted})
  _trackLiveAssets(void Function(PickedAsset asset, int index) onLive) {
    final platform = _platform;
    if (platform is! PickedAssetStreamer) {
      return (subscription: null, emitted: <String>{});
    }
    final emitted = <String>{};
    var index = 0;
    final sub = (platform as PickedAssetStreamer).pickedAssets.listen((asset) {
      if (emitted.add(asset.uri)) onLive(asset, index++);
    }, onError: (Object _) {});
    return (subscription: sub, emitted: emitted);
  }

  /// Generates a JPEG thumbnail for [asset] with at most [maxDimension] pixels
  /// on its longest side.
  ///
  /// Images are decoded and downscaled through [processBytes]. Videos extract a
  /// frame at [at] where
  /// [MediaPickerCapabilities.supportsVideoThumbnails] is true. Android, iOS,
  /// macOS, and Web support video thumbnails. Other platforms throw
  /// `E_UNSUPPORTED_OPERATION`. The method throws `E_UNSUPPORTED_MEDIA` when the
  /// image format cannot be decoded.
  Future<Uint8List> generateThumbnail(
    PickedAsset asset, {
    int maxDimension = 256,
    Duration at = Duration.zero,
    double quality = 0.8,
  }) async {
    if (maxDimension < 1) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'maxDimension must be at least 1',
      );
    }
    if (quality.isNaN || quality < 0 || quality > 1) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'quality must be between 0 and 1',
      );
    }
    if (at < Duration.zero) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'at must not be negative',
      );
    }
    if (asset.kind == MediaKind.video) {
      final caps = await capabilities;
      if (!caps.supportsVideoThumbnails) {
        throw MediaPickerException(
          MediaPickerErrorCode.unsupportedOperation,
          'Video thumbnails are not supported on ${caps.platform}',
        );
      }
      return _platform.videoThumbnail(
        asset,
        maxDimension: maxDimension,
        timeMs: at.inMilliseconds,
      );
    }
    final extension =
        asset.extension.isNotEmpty
            ? asset.extension
            : _extensionForMime(asset.mimeType);
    final bytes = await asset.readBytes();
    final thumb = await processBytes(
      bytes,
      extension,
      MediaProcessingOptions(
        maxWidth: maxDimension,
        maxHeight: maxDimension,
        quality: quality,
        format: OutputFormat.jpeg,
      ),
    );
    try {
      return await thumb.readBytes();
    } finally {
      await deleteAsset(thumb);
    }
  }

  PickOperation _startPickOperation({
    required Object options,
    required PickCancelToken cancelToken,
    required bool isCapture,
  }) {
    final controller = StreamController<PickEvent>.broadcast();
    final result = Completer<PickResult>();
    StreamSubscription<PickProgress>? progressSub;
    StreamSubscription<PickedAsset>? liveSub;

    void emit(PickEvent event) {
      if (!controller.isClosed) controller.add(event);
    }

    Future<void> run() async {
      try {
        emit(PickStarted(options));
        progressSub = progress.listen((p) => emit(PickProgressEvent(p)));
        Set<String> liveEmitted = const <String>{};
        if (_platform is PickedAssetStreamer) {
          final live = _trackLiveAssets(
            (asset, index) => emit(PickAssetEvent(asset, index, 0, live: true)),
          );
          liveSub = live.subscription;
          liveEmitted = live.emitted;
        }
        final resultValue =
            isCapture
                ? await captureWithCancel(
                  options as CaptureMediaOptions,
                  cancelToken,
                )
                : await pickWithCancel(
                  options as PickMediaOptions,
                  cancelToken,
                );
        if (resultValue.canceled) {
          emit(PickFinished(resultValue));
        } else {
          final total = resultValue.assets.length;
          for (var i = 0; i < total; i++) {
            final asset = resultValue.assets[i];
            if (liveEmitted.contains(asset.uri)) continue;
            emit(PickAssetEvent(asset, i, total));
          }
          emit(PickFinished(resultValue));
        }
        if (!result.isCompleted) result.complete(resultValue);
      } on MediaPickerException catch (e, st) {
        if (e.code == MediaPickerErrorCode.canceled) {
          emit(const PickCanceled());
          if (!result.isCompleted) {
            result.completeError(
              e.withOperation(
                isCapture
                    ? MediaPickerErrorOperation.capture
                    : MediaPickerErrorOperation.pick,
              ),
            );
          }
        } else {
          emit(PickFailed(e, st));
          if (!result.isCompleted) result.completeError(e, st);
        }
      } catch (e, st) {
        emit(PickFailed(e, st));
        if (!result.isCompleted) result.completeError(e, st);
      } finally {
        await progressSub?.cancel();
        await liveSub?.cancel();
        if (!controller.isClosed) await controller.close();
      }
    }

    Future.microtask(run);
    return PickOperation.internal(
      options: options,
      isCapture: isCapture,
      cancelToken: cancelToken,
      events: controller.stream,
      result: result.future,
    );
  }

  ProcessingOperation _startProcessing({
    MediaSource? source,
    required MediaProcessingOptions options,
    required Future<PickedAsset> Function() run,
  }) {
    final token = PickCancelToken();
    final controller = StreamController<TransferProgress>.broadcast();
    final result = Completer<PickedAsset>();

    void emit(TransferProgress event) {
      if (!controller.isClosed) controller.add(event);
    }

    Future<void> execute() async {
      try {
        if (token.isCanceled) {
          throw const MediaPickerException(
            MediaPickerErrorCode.canceled,
            'The processing operation was canceled before it started',
            operation: MediaPickerErrorOperation.process,
          );
        }
        emit(const TransferProgress(completed: 0, total: 1));
        final asset = await _withCancelAsset(
          run().then<Object>((a) => a),
          token,
        );
        if (token.isCanceled) {
          throw const MediaPickerException(
            MediaPickerErrorCode.canceled,
            'The processing operation was canceled',
            operation: MediaPickerErrorOperation.process,
          );
        }
        emit(const TransferProgress(completed: 1, total: 1));
        if (!result.isCompleted) {
          result.complete(asset as PickedAsset);
        }
      } on MediaPickerException catch (e) {
        if (!result.isCompleted) {
          result.completeError(
            e.withOperation(MediaPickerErrorOperation.process),
          );
        }
      } catch (e, st) {
        if (!result.isCompleted) result.completeError(e, st);
      } finally {
        if (!controller.isClosed) await controller.close();
      }
    }

    Future.microtask(execute);
    return ProcessingOperation.internal(
      source: source,
      options: options,
      cancelToken: token,
      progress: controller.stream,
      result: result.future,
    );
  }

  Future<Object> _withCancelAsset(
    Future<Object> operation,
    PickCancelToken token,
  ) {
    final canceled = token.whenCanceled.then<Object>((_) {
      throw const MediaPickerException(
        MediaPickerErrorCode.canceled,
        'The operation was canceled',
      );
    });
    return Future.any<Object>([operation, canceled]);
  }

  Future<T> _tagged<T>(String operation, Future<T> Function() run) async {
    try {
      return await run();
    } on MediaPickerException catch (e) {
      throw e.withOperation(operation);
    }
  }

  void _throwIfCanceled(PickCancelToken? token) {
    if (token != null && token.isCanceled) {
      throw const MediaPickerException(
        MediaPickerErrorCode.canceled,
        'The pick was canceled before it started',
      );
    }
  }

  Future<PickResult> _withCancel(
    Future<PickResult> operation,
    PickCancelToken? token,
  ) {
    if (token == null) return operation;
    final canceled = token.whenCanceled.then<PickResult>((_) async {
      // Best effort: also ask the native side to dismiss the dialog.
      unawaited(_platform.cancelActivePicker().catchError((Object _) => false));
      throw const MediaPickerException(
        MediaPickerErrorCode.canceled,
        'The pick was canceled',
      );
    });
    return Future.any<PickResult>([operation, canceled]);
  }

  void _requireFormat(MediaPickerCapabilities caps, OutputFormat format) {
    if (format == OutputFormat.heic && !caps.supportsHeicOutput) {
      throw MediaPickerException(
        MediaPickerErrorCode.unsupportedFormat,
        'HEIC output is not supported on ${caps.platform}; '
        'use OutputFormat.jpeg, png or original',
      );
    }
    if (format == OutputFormat.webp && !caps.supportsWebpOutput) {
      throw MediaPickerException(
        MediaPickerErrorCode.unsupportedFormat,
        'WebP output is not supported on ${caps.platform}; '
        'use OutputFormat.jpeg, png or original',
      );
    }
  }

  void _requireVideoTrimming(
    MediaPickerCapabilities caps,
    MediaProcessingOptions processing,
  ) {
    if (processing.maxVideoDuration != null && !caps.supportsVideoTrimming) {
      throw MediaPickerException(
        MediaPickerErrorCode.unsupportedOperation,
        'Video trimming is not supported on ${caps.platform}',
      );
    }
  }
}

String _extensionForMime(String mime) {
  switch (mime.toLowerCase()) {
    case 'image/jpeg':
    case 'image/jpg':
      return 'jpg';
    case 'image/png':
      return 'png';
    case 'image/heic':
    case 'image/heif':
      return 'heic';
    case 'image/webp':
      return 'webp';
    case 'image/gif':
      return 'gif';
    case 'video/mp4':
      return 'mp4';
    case 'video/quicktime':
      return 'mov';
    case 'video/webm':
      return 'webm';
    default:
      return 'jpg';
  }
}

/// Replaces the backend used by the top-level functions. Pass `null` to
/// restore the real platform backend. Intended for tests.
void debugSetMediaPickerPlatform(MediaPickerPlatform? platform) =>
    MediaPicker.instance.debugSetPlatform(platform);

/// Opens the system photo picker. See [MediaPicker.pick].
Future<PickResult> pickMedia([
  PickMediaOptions options = const PickMediaOptions(),
]) => MediaPicker.instance.pick(options);

/// Opens the picker and allows cancelling the Dart-side wait. See
/// [MediaPicker.pickWithCancel].
Future<PickResult> pickMediaWithCancel(
  PickMediaOptions options,
  PickCancelToken cancelToken,
) => MediaPicker.instance.pickWithCancel(options, cancelToken);

/// Opens the picker and emits typed [PickEvent]s. See [MediaPicker.pickStream].
Stream<PickEvent> pickMediaStream({
  PickMediaOptions options = const PickMediaOptions(),
  PickCancelToken? cancelToken,
}) =>
    MediaPicker.instance.pickStream(options: options, cancelToken: cancelToken);

/// Opens the camera UI for one photo or video. See [MediaPicker.capture].
Future<PickResult> captureMedia([
  CaptureMediaOptions options = const CaptureMediaOptions(),
]) => MediaPicker.instance.capture(options);

/// Opens the camera and allows cancelling the Dart-side wait. See
/// [MediaPicker.captureWithCancel].
Future<PickResult> captureMediaWithCancel(
  CaptureMediaOptions options,
  PickCancelToken cancelToken,
) => MediaPicker.instance.captureWithCancel(options, cancelToken);

/// Android-only process-death recovery. See [MediaPicker.getPendingResult].
Future<PickResult?> getPendingResult({Duration timeout = Duration.zero}) =>
    MediaPicker.instance.getPendingResult(timeout: timeout);

/// Deletes every cached file (or web object URL). See [MediaPicker.clearCache].
Future<int> clearCache() => MediaPicker.instance.clearCache();

/// Prunes cached files by age, total size, or both. See
/// [MediaPicker.pruneCache].
Future<CachePruneResult> pruneCache({Duration? maxAge, int? maxBytes}) =>
    MediaPicker.instance.pruneCache(maxAge: maxAge, maxBytes: maxBytes);

/// Copies an asset into the system gallery. See [MediaPicker.saveToGallery].
Future<bool> saveToGallery(PickedAsset asset) =>
    MediaPicker.instance.saveToGallery(asset);

/// Dismisses the active picker or camera. See
/// [MediaPicker.cancelActivePicker].
Future<bool> cancelActivePicker() => MediaPicker.instance.cancelActivePicker();

/// Progress events for the current or last pick or capture. See
/// [MediaPicker.progress].
Stream<PickProgress> get progress => MediaPicker.instance.progress;

/// Deletes one cached asset. See [MediaPicker.deleteAsset].
Future<void> deleteAsset(PickedAsset asset) =>
    MediaPicker.instance.deleteAsset(asset);

/// Saves a copy of an asset. See [MediaPicker.saveAsset].
Future<void> saveAsset(PickedAsset asset, {String? path}) =>
    MediaPicker.instance.saveAsset(asset, path: path);

/// Processes a copy of an image file. See [MediaPicker.processFile].
Future<PickedAsset> processFile(
  String path, [
  MediaProcessingOptions options = MediaProcessingOptions.none,
]) => MediaPicker.instance.processFile(path, options);

/// Processes a resource by URI. See [MediaPicker.processUri].
Future<PickedAsset> processUri(
  String uri, [
  MediaProcessingOptions options = MediaProcessingOptions.none,
]) => MediaPicker.instance.processUri(uri, options);

/// Processes encoded image bytes. See [MediaPicker.processBytes].
Future<PickedAsset> processBytes(
  Uint8List data,
  String fileExtension, [
  MediaProcessingOptions options = MediaProcessingOptions.none,
]) => MediaPicker.instance.processBytes(data, fileExtension, options);

/// Imports media from a [MediaSource]. See [MediaPicker.importMedia].
Future<PickedAsset> importMedia(
  MediaSource source, [
  MediaProcessingOptions options = MediaProcessingOptions.none,
]) => MediaPicker.instance.importMedia(source, options);

/// Generates a JPEG thumbnail. See [MediaPicker.generateThumbnail].
Future<Uint8List> generateThumbnail(
  PickedAsset asset, {
  int maxDimension = 256,
  Duration at = Duration.zero,
  double quality = 0.8,
}) => MediaPicker.instance.generateThumbnail(
  asset,
  maxDimension: maxDimension,
  at: at,
  quality: quality,
);

/// Starts a pick immediately and returns a [PickOperation]. See
/// [MediaPicker.startPick].
PickOperation startPickMedia([
  PickMediaOptions options = const PickMediaOptions(),
]) => MediaPicker.instance.startPick(options);

/// Starts a capture immediately and returns a [PickOperation]. See
/// [MediaPicker.startCapture].
PickOperation startCaptureMedia([
  CaptureMediaOptions options = const CaptureMediaOptions(),
]) => MediaPicker.instance.startCapture(options);

/// Starts a file processing operation. See [MediaPicker.startProcessFile].
ProcessingOperation startProcessFile(
  String path, [
  MediaProcessingOptions options = MediaProcessingOptions.none,
]) => MediaPicker.instance.startProcessFile(path, options);

/// Starts a URI processing operation. See [MediaPicker.startProcessUri].
ProcessingOperation startProcessUri(
  String uri, [
  MediaProcessingOptions options = MediaProcessingOptions.none,
]) => MediaPicker.instance.startProcessUri(uri, options);

/// Starts a bytes processing operation. See [MediaPicker.startProcessBytes].
ProcessingOperation startProcessBytes(
  Uint8List data,
  String fileExtension, [
  MediaProcessingOptions options = MediaProcessingOptions.none,
]) => MediaPicker.instance.startProcessBytes(data, fileExtension, options);

/// Starts a source import operation. See [MediaPicker.startImportMedia].
ProcessingOperation startImportMedia(
  MediaSource source, [
  MediaProcessingOptions options = MediaProcessingOptions.none,
]) => MediaPicker.instance.startImportMedia(source, options);

/// Imports several sources in order. See [MediaPicker.importMediaList].
Future<List<PickedAsset>> importMediaList(
  List<MediaSource> sources, [
  MediaProcessingOptions options = MediaProcessingOptions.none,
]) => MediaPicker.instance.importMediaList(sources, options);

/// Saves an asset with progress and cancellation. See
/// [MediaPicker.saveAssetStream].
SaveOperation saveAssetStream(
  PickedAsset asset, {
  String? path,
  int chunkSize = PickedAsset.defaultChunkSize,
  PickCancelToken? cancelToken,
}) => MediaPicker.instance.saveAssetStream(
  asset,
  path: path,
  chunkSize: chunkSize,
  cancelToken: cancelToken,
);

/// Re-opens a serialized asset handle. See [MediaPicker.openAssetHandle].
Future<PickedAsset> openAssetHandle(PickedAssetHandle handle) =>
    MediaPicker.instance.openAssetHandle(handle);

/// Exports the default instance's cache summary. See [MediaPicker.cacheInfo].
Future<MediaCacheInfo> cacheInfo() => MediaPicker.instance.cacheInfo();

/// Lists files in the default instance's cache. See
/// [MediaPicker.listCachedAssets].
Future<List<CachedAssetInfo>> listCachedAssets() =>
    MediaPicker.instance.listCachedAssets();

/// Releases one cached asset. See [MediaPicker.releaseAsset].
Future<void> releaseAsset(PickedAsset asset) =>
    MediaPicker.instance.releaseAsset(asset);

/// Reads a media source from the clipboard. See
/// [MediaPicker.readClipboardMedia].
Future<MediaSource?> readClipboardMedia({String? fileName, MediaKind? kind}) =>
    MediaPicker.instance.readClipboardMedia(fileName: fileName, kind: kind);

/// Reads and imports the first clipboard media item. See
/// [MediaPicker.importClipboard].
Future<PickedAsset?> importClipboard([
  MediaProcessingOptions options = MediaProcessingOptions.none,
  String? fileName,
  MediaKind? kind,
]) => MediaPicker.instance.importClipboard(options, fileName, kind);

/// What this platform can do. See [MediaPicker.capabilities].
Future<MediaPickerCapabilities> get mediaPickerCapabilities =>
    MediaPicker.instance.capabilities;

/// Re-queries platform capabilities. See [MediaPicker.refreshCapabilities].
Future<MediaPickerCapabilities> refreshMediaPickerCapabilities() =>
    MediaPicker.instance.refreshCapabilities();
