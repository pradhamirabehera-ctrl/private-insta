import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../api.dart';
import '../reels/reels_api.dart';
import 'filter_math.dart';

/// Image filter preview: pick a photo, try presets, tune brightness /
/// contrast / saturation with live preview, then export.
///
/// Preview is client-side only ([ColorFiltered] + [buildFilterMatrix]).
/// "Export" uploads the original to POST /media/process-image, which
/// re-applies the same adjustments server-side (Sharp or FFmpeg) and
/// returns a stored image URL. The named preset is honoured server-side
/// only when Sharp is installed — otherwise the stored image keeps the
/// slider adjustments but not the preset; the in-app preview always shows
/// the full effect.
///
/// When opened from Create Post with [initialImage], "Use this filtered
/// image" pops the exported URL back to the caller instead of just
/// showing it.
class FilterPreviewScreen extends StatefulWidget {
  const FilterPreviewScreen({super.key, required this.api, this.initialImage});

  final ApiClient api;

  /// Pre-selected image (from the Create Post flow). Null = pick one here.
  final XFile? initialImage;

  @override
  State<FilterPreviewScreen> createState() => _FilterPreviewScreenState();
}

class _FilterPreviewScreenState extends State<FilterPreviewScreen> {
  final _picker = ImagePicker();
  late final ReelsApi _mediaApi;

  XFile? _image;
  ImageFilterPreset _preset = ImageFilterPreset.none;
  double _brightness = 0; // -100..100
  double _contrast = 100; // 0..200
  double _saturation = 100; // 0..200
  bool _isExporting = false;
  String? _exportedUrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _mediaApi = ReelsApi(widget.api);
    _image = widget.initialImage;
  }

  Future<void> _pick(ImageSource source) async {
    try {
      final image = await _picker.pickImage(source: source, maxWidth: 2048, imageQuality: 90);
      if (image != null) {
        setState(() {
          _image = image;
          _exportedUrl = null;
          _error = null;
        });
      }
    } catch (e) {
      setState(() => _error = 'Could not pick an image: $e');
    }
  }

  Future<void> _export() async {
    if (_image == null) return;
    setState(() {
      _isExporting = true;
      _error = null;
      _exportedUrl = null;
    });
    try {
      final url = await _mediaApi.processImage(
        image: File(_image!.path),
        filter: _preset.apiName,
        brightness: _brightness.round(),
        contrast: _contrast.round(),
        saturation: _saturation.round(),
      );
      if (!mounted) return;
      setState(() => _exportedUrl = url.isEmpty ? null : url);
      if (mounted && _exportedUrl == null) {
        setState(() => _error = 'Server did not return an image URL.');
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Export failed: $e');
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Widget _slider(String label, double value, double min, double max, ValueChanged<double> onChanged) {
    return Row(
      children: [
        SizedBox(width: 96, child: Text(label)),
        Expanded(
          child: Slider(value: value, min: min, max: max, onChanged: onChanged),
        ),
        SizedBox(width: 44, child: Text(value.round().toString(), textAlign: TextAlign.end)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final matrix = buildFilterMatrix(
      preset: _preset,
      brightness: _brightness.round(),
      contrast: _contrast.round(),
      saturation: _saturation.round(),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Filters')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_image != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: ColorFiltered(
                  colorFilter: ColorFilter.matrix(matrix),
                  child: Image.file(File(_image!.path), height: 320, fit: BoxFit.cover),
                ),
              )
            else
              Container(
                height: 240,
                decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).colorScheme.outline),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Center(child: Text('No image selected')),
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.photo_library),
                    label: const Text('Gallery'),
                    onPressed: () => _pick(ImageSource.gallery),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.camera_alt),
                    label: const Text('Camera'),
                    onPressed: () => _pick(ImageSource.camera),
                  ),
                ),
              ],
            ),
            if (_image != null) ...[
              const SizedBox(height: 16),
              SizedBox(
                height: 96,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: ImageFilterPreset.values.map((preset) {
                    final selected = preset == _preset;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: GestureDetector(
                        onTap: () => setState(() => _preset = preset),
                        child: Column(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: ColorFiltered(
                                colorFilter: ColorFilter.matrix(
                                  buildFilterMatrix(preset: preset),
                                ),
                                child: Image.file(
                                  File(_image!.path),
                                  width: 64,
                                  height: 64,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              preset.label,
                              style: TextStyle(
                                fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                                color: selected
                                    ? Theme.of(context).colorScheme.primary
                                    : null,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 8),
              _slider('Brightness', _brightness, -100, 100, (v) => setState(() => _brightness = v)),
              _slider('Contrast', _contrast, 0, 200, (v) => setState(() => _contrast = v)),
              _slider('Saturation', _saturation, 0, 200, (v) => setState(() => _saturation = v)),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _isExporting ? null : _export,
                child: _isExporting
                    ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Export filtered image'),
              ),
            ],
            if (_exportedUrl != null) ...[
              const SizedBox(height: 12),
              Text(
                'Exported: $_exportedUrl',
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 4),
              const Text(
                'Note: the named preset is applied server-side only when Sharp is installed; brightness / contrast / saturation are always applied.',
                style: TextStyle(fontSize: 12),
              ),
              if (widget.initialImage != null) ...[
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(_exportedUrl),
                  child: const Text('Use this filtered image'),
                ),
              ],
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
    );
  }
}
