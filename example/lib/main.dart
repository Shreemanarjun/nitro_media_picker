import 'package:flutter/material.dart';
import 'package:nitro_media_picker/nitro_media_picker.dart';

import 'gallery_picker_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MediaPickerDemoApp());
}

class MediaPickerDemoApp extends StatelessWidget {
  const MediaPickerDemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'nitro_media_picker',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.indigo),
      home: const MediaPickerPage(),
    );
  }
}

class MediaPickerPage extends StatefulWidget {
  const MediaPickerPage({super.key});

  @override
  State<MediaPickerPage> createState() => _MediaPickerPageState();
}

class _MediaPickerPageState extends State<MediaPickerPage> {
  List<PickedAsset> _assets = const [];
  MediaPickerCapabilities? _caps;
  String _status = 'Reading platform capabilities...';
  bool _busy = false;

  Future<void> _run(String label, Future<PickResult?> Function() action) async {
    setState(() {
      _busy = true;
      _status = label;
    });
    try {
      final result = await action();
      if (!mounted) return;
      if (result == null || result.canceled) {
        setState(() => _status = '$label: canceled');
      } else {
        setState(() {
          _assets = result.assets;
          _status = '$label: ${result.assets.length} item(s)';
        });
      }
    } on MediaPickerException catch (e) {
      if (!mounted) return;
      setState(() => _status = '$label failed: ${e.code} — ${e.message}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = '$label failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearCache() async {
    final n = await clearCache();
    if (!mounted) return;
    setState(() {
      _assets = const [];
      _status = 'Cleared $n cached file(s)';
    });
  }

  Future<void> _openGallery() async {
    final result = await Navigator.of(context).push<List<PickedAsset>>(
      MaterialPageRoute(
        builder: (_) => const GalleryPickerScreen(maxSelection: 5),
      ),
    );
    if (!mounted) return;
    if (result == null || result.isEmpty) {
      setState(() => _status = 'Custom gallery: canceled');
    } else {
      setState(() {
        _assets = result;
        _status = 'Custom gallery: ${result.length} item(s)';
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    try {
      final caps = await MediaPicker.instance.capabilities;
      if (!mounted) return;
      setState(() {
        _caps = caps;
        _status =
            '${caps.platform}: pick=${caps.canPick} '
            'capture=${caps.canCapture} heic=${caps.supportsHeicOutput} '
            'pending=${caps.supportsPendingResult}';
      });
      // Android can finish a pick after the process was restarted; collect it.
      final pending = await getPendingResult();
      if (pending != null && pending.hasResult) {
        debugPrint(
          'nitro_media_picker recovered: count=${pending.assets.length} '
          'files=${pending.assets.map((a) => a.fileName).join(',')}',
        );
      }
      if (pending != null && pending.hasResult && mounted) {
        setState(() {
          _assets = pending.assets;
          _status = 'Recovered ${pending.assets.length} pending item(s)';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'Capabilities failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final caps = _caps;
    final canPick = !_busy && (caps?.canPick ?? false);
    final canCapture = !_busy && (caps?.canCapture ?? false);
    final canVideo = canCapture && (caps?.supportsVideo ?? false);
    final canHeic = caps?.supportsHeicOutput ?? false;
    return Scaffold(
      appBar: AppBar(title: const Text('nitro_media_picker')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SelectableText(
              _status,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: !canPick
                      ? null
                      : () => _run(
                          'Pick photo',
                          () => pickMedia(
                            const PickMediaOptions(
                              processing: MediaProcessingOptions(
                                maxWidth: 1600,
                                maxHeight: 1600,
                                quality: 0.85,
                              ),
                            ),
                          ),
                        ),
                  child: const Text('Pick photo'),
                ),
                FilledButton(
                  onPressed: !canPick
                      ? null
                      : () => _run(
                          'Pick media',
                          () => pickMedia(
                            const PickMediaOptions(
                              mediaKinds: [MediaKind.image, MediaKind.video],
                              selectionLimit: 5,
                              processing: MediaProcessingOptions(
                                maxWidth: 2048,
                                format: OutputFormat.jpeg,
                              ),
                            ),
                          ),
                        ),
                  child: const Text('Pick media (up to 5)'),
                ),
                if (canHeic)
                  FilledButton(
                    onPressed: !canPick
                        ? null
                        : () => _run(
                            'Pick HEIC',
                            () => pickMedia(
                              const PickMediaOptions(
                                processing: MediaProcessingOptions(
                                  maxWidth: 2048,
                                  format: OutputFormat.heic,
                                ),
                              ),
                            ),
                          ),
                    child: const Text('Pick photo as HEIC'),
                  ),
                OutlinedButton(
                  onPressed: !_busy ? _openGallery : null,
                  child: const Text('Custom gallery picker'),
                ),
                OutlinedButton(
                  onPressed: !_busy ? _clearCache : null,
                  child: const Text('Clear cache'),
                ),
                OutlinedButton(
                  onPressed: canCapture
                      ? () => _run(
                          'Take photo',
                          () => captureMedia(
                            const CaptureMediaOptions(
                              processing: MediaProcessingOptions(
                                maxWidth: 1600,
                                maxHeight: 1600,
                              ),
                            ),
                          ),
                        )
                      : null,
                  child: Text(
                    caps == null
                        ? 'Take photo'
                        : 'Take photo${caps.canCapture ? '' : ' (unsupported)'}',
                  ),
                ),
                OutlinedButton(
                  onPressed: canVideo
                      ? () => _run(
                          'Record video',
                          () => captureMedia(
                            const CaptureMediaOptions(
                              kind: MediaKind.video,
                              maxDuration: Duration(seconds: 15),
                            ),
                          ),
                        )
                      : null,
                  child: const Text('Record video'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.separated(
                itemCount: _assets.length,
                separatorBuilder: (_, _) => const Divider(),
                itemBuilder: (context, index) {
                  final a = _assets[index];
                  return ListTile(
                    leading: Icon(
                      a.kind == MediaKind.video
                          ? Icons.video_library
                          : Icons.image,
                    ),
                    title: Text(a.fileName),
                    subtitle: Text(
                      '${a.kind.name} · ${a.width}x${a.height} · '
                      '${a.mimeType} · '
                      '${(a.fileSize / 1024).toStringAsFixed(1)} KB'
                      '${a.durationMs > 0 ? ' · ${a.duration.inSeconds}s' : ''}\n'
                      '${a.path ?? a.uri}',
                    ),
                    isThreeLine: true,
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
