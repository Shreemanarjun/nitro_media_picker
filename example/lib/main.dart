import 'package:flutter/material.dart';
import 'package:nitro_media_picker/nitro_media_picker.dart';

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
  String _status = 'Pick photos or videos, or capture them with the camera.';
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
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = '$label failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    // Android can finish a pick after the process was restarted; collect it.
    getPendingResult().then((result) {
      if (result != null && result.hasResult && mounted) {
        setState(() {
          _assets = result.assets;
          _status = 'Recovered ${result.assets.length} pending item(s)';
        });
      }
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('nitro_media_picker')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_status, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _run(
                            'Pick image',
                            () => pickMedia(
                              const PickMediaOptions(
                                maxWidth: 1600,
                                maxHeight: 1600,
                                quality: 0.85,
                              ),
                            ),
                          ),
                  child: const Text('Pick photo'),
                ),
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _run(
                            'Pick mixed',
                            () => pickMedia(
                              const PickMediaOptions(
                                mediaKinds: [MediaKind.image, MediaKind.video],
                                selectionLimit: 5,
                                orderedSelection: true,
                              ),
                            ),
                          ),
                  child: const Text('Pick media'),
                ),
                OutlinedButton(
                  onPressed: _busy || !isCameraAvailable()
                      ? null
                      : () => _run(
                            'Capture photo',
                            () => captureMedia(
                              const CaptureMediaOptions(
                                maxWidth: 1600,
                                maxHeight: 1600,
                              ),
                            ),
                          ),
                  child: const Text('Take photo'),
                ),
                OutlinedButton(
                  onPressed: _busy || !isCameraAvailable()
                      ? null
                      : () => _run(
                            'Capture video',
                            () => captureMedia(
                              const CaptureMediaOptions(
                                kind: MediaKind.video,
                                maxDuration: 15,
                              ),
                            ),
                          ),
                  child: const Text('Record video'),
                ),
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _run('Clear cache', () async {
                            final n = await clearCache();
                            return PickResult.picked([
                              PickedAsset(
                                path: '',
                                uri: '',
                                kind: MediaKind.image,
                                mimeType: '',
                                width: 0,
                                height: 0,
                                fileSize: n,
                                fileName: 'removed $n file(s)',
                                durationMs: 0,
                              ),
                            ]);
                          }),
                  child: const Text('Clear cache'),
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
                      '${(a.fileSize / 1024).toStringAsFixed(1)} KB'
                      '${a.durationMs > 0 ? ' · ${a.duration.inSeconds}s' : ''}\n${a.path}',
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
