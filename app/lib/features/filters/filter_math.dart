/// Colour-matrix math for image filters.
///
/// A filter is a 4x5 matrix (row-major, 20 doubles) used with Flutter's
/// [ColorFilter.matrix] for the live preview, and mirrored server-side by
/// POST /media/process-image (brightness/contrast/saturation via Sharp or
/// FFmpeg `eq`; named presets only via Sharp — see backend/src/media.js).
///
/// All work is pure Dart — no extra package needed.

/// Preset filter names shown in the UI. 'none' is the unfiltered image.
enum ImageFilterPreset { none, grayscale, sepia, vintage, noir, warm, cool }

extension ImageFilterPresetLabel on ImageFilterPreset {
  String get label => switch (this) {
        ImageFilterPreset.none => 'Original',
        ImageFilterPreset.grayscale => 'Grayscale',
        ImageFilterPreset.sepia => 'Sepia',
        ImageFilterPreset.vintage => 'Vintage',
        ImageFilterPreset.noir => 'Noir',
        ImageFilterPreset.warm => 'Warm',
        ImageFilterPreset.cool => 'Cool',
      };

  /// Name sent to the backend (`filter` query param).
  String get apiName => name;
}

/// Multiply two 4x5 colour matrices: result applies [b] first, then [a].
List<double> multiplyMatrix(List<double> a, List<double> b) {
  final out = List<double>.filled(20, 0);
  for (var row = 0; row < 4; row++) {
    for (var col = 0; col < 4; col++) {
      var sum = 0.0;
      for (var k = 0; k < 4; k++) {
        sum += a[row * 5 + k] * b[k * 5 + col];
      }
      out[row * 5 + col] = sum;
    }
    // Translation column: a * b's offset + a's own offset.
    var offset = a[row * 5 + 4];
    for (var k = 0; k < 4; k++) {
      offset += a[row * 5 + k] * b[k * 5 + 4];
    }
    out[row * 5 + 4] = offset;
  }
  return out;
}

List<double> _identity() => [
      1, 0, 0, 0, 0, //
      0, 1, 0, 0, 0, //
      0, 0, 1, 0, 0, //
      0, 0, 0, 1, 0,
    ];

/// Grayscale via Rec. 709 luminance weights.
List<double> _grayscale() => [
      0.2126, 0.7152, 0.0722, 0, 0, //
      0.2126, 0.7152, 0.0722, 0, 0, //
      0.2126, 0.7152, 0.0722, 0, 0, //
      0, 0, 0, 1, 0,
    ];

List<double> _sepia() => [
      0.393, 0.769, 0.189, 0, 0, //
      0.349, 0.686, 0.168, 0, 0, //
      0.272, 0.534, 0.131, 0, 0, //
      0, 0, 0, 1, 0,
    ];

/// Vintage: sepia softened toward the original, slightly lifted blacks.
List<double> _vintage() => [
      0.55, 0.45, 0.12, 0, 0.04, //
      0.42, 0.55, 0.12, 0, 0.03, //
      0.30, 0.42, 0.28, 0, 0.02, //
      0, 0, 0, 1, 0,
    ];

/// Noir: high-contrast grayscale.
List<double> _noir() {
  final gray = _grayscale();
  const contrast = 1.4;
  const offset = (1 - contrast) * 0.5;
  // Explicit <double> — bare `0` literals would infer List<num>.
  final contrastMatrix = <double>[
    contrast, 0.0, 0.0, 0.0, offset, //
    0.0, contrast, 0.0, 0.0, offset, //
    0.0, 0.0, contrast, 0.0, offset, //
    0.0, 0.0, 0.0, 1.0, 0.0,
  ];
  return multiplyMatrix(contrastMatrix, gray);
}

List<double> _warm() => [
      1.08, 0, 0, 0, 0, //
      0, 1.0, 0, 0, 0, //
      0, 0, 0.92, 0, 0, //
      0, 0, 0, 1, 0,
    ];

List<double> _cool() => [
      0.92, 0, 0, 0, 0, //
      0, 1.0, 0, 0, 0, //
      0, 0, 1.08, 0, 0, //
      0, 0, 0, 1, 0,
    ];

List<double> _presetMatrix(ImageFilterPreset preset) => switch (preset) {
      ImageFilterPreset.none => _identity(),
      ImageFilterPreset.grayscale => _grayscale(),
      ImageFilterPreset.sepia => _sepia(),
      ImageFilterPreset.vintage => _vintage(),
      ImageFilterPreset.noir => _noir(),
      ImageFilterPreset.warm => _warm(),
      ImageFilterPreset.cool => _cool(),
    };

/// Brightness: [value] in -1..1 (0 = unchanged), added to R/G/B.
List<double> _brightnessMatrix(double value) => [
      1, 0, 0, 0, value, //
      0, 1, 0, 0, value, //
      0, 0, 1, 0, value, //
      0, 0, 0, 1, 0,
    ];

/// Contrast: [value] in 0..2 (1 = unchanged), scaled around 0.5.
List<double> _contrastMatrix(double value) {
  final offset = (1 - value) * 0.5;
  return [
    value, 0, 0, 0, offset, //
    0, value, 0, 0, offset, //
    0, 0, value, 0, offset, //
    0, 0, 0, 1, 0,
  ];
}

/// Saturation: [value] in 0..2 (1 = unchanged, 0 = grayscale).
List<double> _saturationMatrix(double value) {
  const lumR = 0.2126, lumG = 0.7152, lumB = 0.0722;
  final r = (1 - value) * lumR, g = (1 - value) * lumG, b = (1 - value) * lumB;
  return [
    r + value, g, b, 0, 0, //
    r, g + value, b, 0, 0, //
    r, g, b + value, 0, 0, //
    0, 0, 0, 1, 0,
  ];
}

/// Build the full filter matrix: preset first, then saturation, contrast,
/// brightness (applied in that order).
///
/// Sliders use the same ranges as the backend: brightness -100..100,
/// contrast 0..200, saturation 0..200 (100 = unchanged).
List<double> buildFilterMatrix({
  required ImageFilterPreset preset,
  int brightness = 0,
  int contrast = 100,
  int saturation = 100,
}) {
  var matrix = _presetMatrix(preset);
  matrix = multiplyMatrix(
    _saturationMatrix(saturation / 100),
    matrix,
  );
  matrix = multiplyMatrix(_contrastMatrix(contrast / 100), matrix);
  matrix = multiplyMatrix(_brightnessMatrix(brightness / 100), matrix);
  return matrix;
}
