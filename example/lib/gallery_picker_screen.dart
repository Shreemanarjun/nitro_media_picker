import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:nitro_media_picker/gallery.dart';

/// Custom photo-library picker built on `package:nitro_media_picker/gallery.dart`.
///
/// The system picker remains permission-free. This screen is the opt-in
/// gallery layer: it asks for photo-library permission, lists albums and
/// assets with pagination, loads native thumbnails into an `Image.file` grid,
/// and imports only the selected originals through `galleryFile`.
class GalleryPickerScreen extends StatefulWidget {
  const GalleryPickerScreen({super.key, this.maxSelection = 5});

  final int maxSelection;

  @override
  State<GalleryPickerScreen> createState() => _GalleryPickerScreenState();
}

class _GalleryPickerScreenState extends State<GalleryPickerScreen> {
  static const int _pageSize = 60;
  static const int _thumbnailDimension = 256;

  final ScrollController _scrollController = ScrollController();
  final Map<String, Future<PickedAsset>> _thumbnailFutures = {};
  final Map<String, PickedAsset> _loadedThumbnails = {};
  final Map<String, PickedAsset> _capturedAssets = {};
  final Set<String> _selectedIds = <String>{};

  MediaPickerCapabilities? _caps;
  GalleryPermission? _permission;
  List<GalleryAlbum> _albums = const [];
  String? _selectedAlbumId;
  List<GalleryAsset> _assets = const [];
  int _offset = 0;
  bool _hasMore = true;
  bool _loading = true;
  bool _loadingMore = false;
  bool _importing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    unawaited(_initialize());
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    for (final thumbnail in _loadedThumbnails.values) {
      unawaited(thumbnail.release());
    }
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 400) {
      unawaited(_loadMore());
    }
  }

  Future<void> _initialize() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final caps = await MediaPicker.instance.capabilities;
      if (!mounted) return;
      if (!caps.supportsGallery) {
        setState(() {
          _caps = caps;
          _loading = false;
          _error = 'Gallery access is not supported on ${caps.platform}';
        });
        return;
      }
      final permission = await galleryPermission();
      if (!mounted) return;
      setState(() {
        _caps = caps;
        _permission = permission;
      });
      if (permission.canRead) {
        await _loadGallery();
      } else {
        setState(() => _loading = false);
      }
    } on MediaPickerException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '${e.code}: ${e.message}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _requestPermission() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final permission = await galleryPermission(request: true);
      if (!mounted) return;
      setState(() => _permission = permission);
      if (permission.canRead) {
        await _loadGallery();
      } else {
        setState(() => _loading = false);
      }
    } on MediaPickerException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '${e.code}: ${e.message}';
      });
    }
  }

  Future<void> _loadGallery() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final albums = await galleryAlbums();
      if (!mounted) return;
      final selectedExists =
          _selectedAlbumId == null ||
          albums.any((album) => album.id == _selectedAlbumId);
      setState(() {
        _albums = albums;
        if (!selectedExists) _selectedAlbumId = null;
      });
      await _loadAssets(reset: true);
    } on MediaPickerException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '${e.code}: ${e.message}';
      });
    }
  }

  Future<void> _loadAssets({required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
        _assets = const [];
        _offset = 0;
        _hasMore = true;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }
    try {
      final page = await galleryAssets(
        albumId: _selectedAlbumId,
        offset: reset ? 0 : _offset,
        limit: _pageSize,
      );
      if (!mounted) return;
      setState(() {
        if (reset) {
          _assets = page;
          _offset = page.length;
          _hasMore = page.length == _pageSize;
        } else {
          _assets = [..._assets, ...page];
          _offset += page.length;
          _hasMore = page.length == _pageSize;
        }
        _loading = false;
        _loadingMore = false;
      });
    } on MediaPickerException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _hasMore = false;
        _error = '${e.code}: ${e.message}';
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore || _importing) return;
    if (_loadingMore) return;
    setState(() => _loadingMore = true);
    await _loadAssets(reset: false);
  }

  Future<void> _selectAlbum(GalleryAlbum album) async {
    final newId = album.id;
    if (newId == _selectedAlbumId) return;
    setState(() {
      _selectedAlbumId = newId;
      _selectedIds.clear();
    });
    await _loadAssets(reset: true);
  }

  Future<PickedAsset> _thumbnailFor(String assetId) {
    return _thumbnailFutures.putIfAbsent(assetId, () async {
      final asset = await galleryThumbnail(
        assetId,
        maxDimension: _thumbnailDimension,
      );
      _loadedThumbnails[assetId] = asset;
      return asset;
    });
  }

  void _toggleSelection(String assetId) {
    if (_importing) return;
    setState(() {
      if (_selectedIds.remove(assetId)) return;
      if (_selectedIds.length >= widget.maxSelection) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              content: Text(
                'You can select up to ${widget.maxSelection} items',
              ),
            ),
          );
        return;
      }
      _selectedIds.add(assetId);
    });
  }

  Future<void> _capture() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final result = await captureMedia(
        const CaptureMediaOptions(
          processing: MediaProcessingOptions(maxDimension: 2048),
        ),
      );
      if (!mounted) return;
      final captured = result.single;
      if (captured == null) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(const SnackBar(content: Text('Capture canceled')));
        return;
      }
      final key = 'camera-${DateTime.now().microsecondsSinceEpoch}';
      _capturedAssets[key] = captured;
      if (_selectedIds.length < widget.maxSelection) {
        _selectedIds.add(key);
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            const SnackBar(content: Text('Captured item added to selection')),
          );
      } else {
        await captured.release();
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            const SnackBar(content: Text('Selection is already full')),
          );
      }
    } on MediaPickerException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text('${e.code}: ${e.message}')));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _confirmSelection() async {
    if (_selectedIds.isEmpty || _importing) return;
    setState(() => _importing = true);
    final imported = <PickedAsset>[];
    try {
      for (final id in _selectedIds) {
        final captured = _capturedAssets[id];
        if (captured != null) {
          imported.add(captured);
          continue;
        }
        imported.add(
          await galleryFile(
            id,
            const MediaProcessingOptions(maxDimension: 2048, quality: 0.85),
          ),
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop<List<PickedAsset>>(imported);
    } on MediaPickerException catch (e) {
      for (final asset in imported) {
        unawaited(asset.release());
      }
      if (!mounted) return;
      setState(() => _importing = false);
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text('${e.code}: ${e.message}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final permission = _permission;
    final caps = _caps;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Custom gallery picker'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Text(
                '${_selectedIds.length}/${widget.maxSelection}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (permission == GalleryPermission.limited)
            _LimitedAccessBanner(
              canRequestMore: caps?.supportsLimitedAccess ?? false,
              onManage: _requestPermission,
            ),
          if (permission != null && permission.canRead)
            _AlbumStrip(
              albums: _albums,
              selectedAlbumId: _selectedAlbumId,
              thumbnailFor: (id) async => (await _thumbnailFor(id)).path,
              onSelected: _selectAlbum,
            ),
          Expanded(child: _buildBody()),
        ],
      ),
      bottomNavigationBar: permission != null && permission.canRead
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton.icon(
                  onPressed: _selectedIds.isEmpty || _importing
                      ? null
                      : _confirmSelection,
                  icon: _importing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check_circle_outline),
                  label: Text(
                    _selectedIds.isEmpty
                        ? 'Select photos or videos'
                        : 'Use ${_selectedIds.length} selected',
                  ),
                ),
              ),
            )
          : null,
    );
  }

  Widget _buildBody() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 42),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _initialize,
                child: const Text('Try again'),
              ),
            ],
          ),
        ),
      );
    }
    final permission = _permission;
    if (permission == null || _loading && _assets.isEmpty && _albums.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!permission.canRead) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.photo_library_outlined, size: 48),
              const SizedBox(height: 16),
              Text(switch (permission) {
                GalleryPermission.notDetermined =>
                  'Allow photo-library access to browse your photos here.',
                GalleryPermission.denied => 'Photo-library access is denied. Allow Photos access in Settings.',
                GalleryPermission.restricted =>
                  'Photo-library access is restricted on this device.',
                _ => 'Photo-library access is unavailable.',
              }, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              if (permission == GalleryPermission.notDetermined ||
                  permission == GalleryPermission.denied)
                FilledButton(
                  onPressed: _requestPermission,
                  child: const Text('Allow photo access'),
                ),
            ],
          ),
        ),
      );
    }
    if (_assets.isEmpty && !_loading) {
      return RefreshIndicator(
        onRefresh: () => _loadAssets(reset: true),
        child: ListView(
          children: const [
            SizedBox(height: 140),
            Center(child: Text('No photos or videos in this album')),
          ],
        ),
      );
    }
    final showCameraTile = (_caps?.canCapture ?? false);
    final itemCount = _assets.length + (showCameraTile ? 1 : 0);
    return RefreshIndicator(
      onRefresh: () => _loadAssets(reset: true),
      child: CustomScrollView(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.all(4),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 140,
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
              ),
              delegate: SliverChildBuilderDelegate((context, index) {
                if (showCameraTile && index == 0) {
                  return _CameraTile(onTap: _capture);
                }
                final asset = _assets[index - (showCameraTile ? 1 : 0)];
                return _GalleryGridTile(
                  asset: asset,
                  selected: _selectedIds.contains(asset.id),
                  thumbnailFuture: _thumbnailFor(asset.id),
                  cacheSize: _thumbnailDimension,
                  onTap: () => _toggleSelection(asset.id),
                );
              }, childCount: itemCount),
            ),
          ),
          if (_loadingMore)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              ),
            ),
        ],
      ),
    );
  }
}

class _LimitedAccessBanner extends StatelessWidget {
  const _LimitedAccessBanner({
    required this.canRequestMore,
    required this.onManage,
  });

  final bool canRequestMore;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            const Icon(Icons.info_outline, size: 20),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Limited access: showing only the photos you shared with the app.',
              ),
            ),
            if (canRequestMore)
              TextButton(onPressed: onManage, child: const Text('Manage')),
          ],
        ),
      ),
    );
  }
}

class _AlbumStrip extends StatelessWidget {
  const _AlbumStrip({
    required this.albums,
    required this.selectedAlbumId,
    required this.thumbnailFor,
    required this.onSelected,
  });

  final List<GalleryAlbum> albums;
  final String? selectedAlbumId;
  final Future<String?> Function(String assetId) thumbnailFor;
  final ValueChanged<GalleryAlbum> onSelected;

  @override
  Widget build(BuildContext context) {
    if (albums.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 56,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        itemCount: albums.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final album = albums[index];
          final selected = album.id == selectedAlbumId;
          final coverId = album.coverAssetId;
          return ChoiceChip(
            selected: selected,
            onSelected: (_) => onSelected(album),
            avatar: coverId == null
                ? const CircleAvatar(child: Icon(Icons.photo_album))
                : ClipOval(
                    child: FutureBuilder<String?>(
                      future: thumbnailFor(coverId),
                      builder: (context, snapshot) {
                        final path = snapshot.data;
                        if (path == null) {
                          return const SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          );
                        }
                        return Image.file(
                          File(path),
                          width: 24,
                          height: 24,
                          fit: BoxFit.cover,
                          cacheWidth: 48,
                          errorBuilder: (_, _, _) =>
                              const Icon(Icons.photo_album, size: 16),
                        );
                      },
                    ),
                  ),
            label: Text('${album.name} (${album.assetCount})'),
          );
        },
      ),
    );
  }
}

class _GalleryGridTile extends StatelessWidget {
  const _GalleryGridTile({
    required this.asset,
    required this.selected,
    required this.thumbnailFuture,
    required this.cacheSize,
    required this.onTap,
  });

  final GalleryAsset asset;
  final bool selected;
  final Future<PickedAsset> thumbnailFuture;
  final int cacheSize;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    final cachePixels = (cacheSize * devicePixelRatio).round();
    return GestureDetector(
      onTap: onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: FutureBuilder<PickedAsset>(
              future: thumbnailFuture,
              builder: (context, snapshot) {
                final path = snapshot.data?.path;
                if (snapshot.hasError || (snapshot.hasData && path == null)) {
                  return ColoredBox(
                    color: scheme.surfaceContainerHighest,
                    child: const Icon(Icons.broken_image_outlined),
                  );
                }
                if (path == null) {
                  return ColoredBox(
                    color: scheme.surfaceContainerHighest,
                    child: const Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  );
                }
                return Image.file(
                  File(path),
                  fit: BoxFit.cover,
                  cacheWidth: cachePixels,
                  cacheHeight: cachePixels,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => ColoredBox(
                    color: scheme.surfaceContainerHighest,
                    child: const Icon(Icons.broken_image_outlined),
                  ),
                );
              },
            ),
          ),
          if (asset.isVideo)
            Positioned(
              right: 6,
              bottom: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.play_arrow, color: Colors.white, size: 14),
                    Text(
                      _formatDuration(asset.duration),
                      style: const TextStyle(color: Colors.white, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ),
          Positioned(
            top: 6,
            right: 6,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: selected ? scheme.primary : Colors.black38,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
              ),
              child: selected
                  ? Checkbox(
                      value: true,
                      onChanged: (_) => onTap(),
                      fillColor: WidgetStatePropertyAll(scheme.primary),
                      checkColor: scheme.onPrimary,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _CameraTile extends StatelessWidget {
  const _CameraTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.primaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.photo_camera_outlined, color: scheme.onPrimaryContainer),
            const SizedBox(height: 6),
            Text('Camera', style: TextStyle(color: scheme.onPrimaryContainer)),
          ],
        ),
      ),
    );
  }
}

String _formatDuration(Duration duration) {
  final minutes = duration.inMinutes;
  final seconds = duration.inSeconds.remainder(60);
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}
