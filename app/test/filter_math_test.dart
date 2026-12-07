import 'package:flutter_test/flutter_test.dart';
import 'package:private_insta/features/filters/filter_math.dart';

void main() {
  test('none preset with neutral sliders is the identity matrix', () {
    final matrix = buildFilterMatrix(preset: ImageFilterPreset.none);
    expect(matrix, [
      1, 0, 0, 0, 0, //
      0, 1, 0, 0, 0, //
      0, 0, 1, 0, 0, //
      0, 0, 0, 1, 0,
    ]);
  });

  test('grayscale rows use Rec. 709 luminance weights', () {
    final matrix = buildFilterMatrix(preset: ImageFilterPreset.grayscale);
    for (var row = 0; row < 3; row++) {
      expect(matrix[row * 5 + 0], closeTo(0.2126, 0.0001));
      expect(matrix[row * 5 + 1], closeTo(0.7152, 0.0001));
      expect(matrix[row * 5 + 2], closeTo(0.0722, 0.0001));
    }
  });

  test('brightness slider shifts only the offset column', () {
    final matrix = buildFilterMatrix(preset: ImageFilterPreset.none, brightness: 50);
    expect(matrix[4], closeTo(0.5, 0.0001));
    expect(matrix[9], closeTo(0.5, 0.0001));
    expect(matrix[14], closeTo(0.5, 0.0001));
    expect(matrix[0], 1.0);
  });

  test('saturation 0 equals grayscale', () {
    final desaturated = buildFilterMatrix(preset: ImageFilterPreset.none, saturation: 0);
    final grayscale = buildFilterMatrix(preset: ImageFilterPreset.grayscale);
    for (var i = 0; i < 20; i++) {
      expect(desaturated[i], closeTo(grayscale[i], 0.0001));
    }
  });

  test('sepia preset uses the classic sepia matrix', () {
    final matrix = buildFilterMatrix(preset: ImageFilterPreset.sepia);
    expect(matrix[0], closeTo(0.393, 0.0001));
    expect(matrix[1], closeTo(0.769, 0.0001));
    expect(matrix[2], closeTo(0.189, 0.0001));
    expect(matrix[5], closeTo(0.349, 0.0001));
    expect(matrix[18], 1.0); // alpha row: [0, 0, 0, 1, 0]
    expect(matrix[19], 0.0);
  });

  test('vintage lifts the blacks (positive offset column)', () {
    final matrix = buildFilterMatrix(preset: ImageFilterPreset.vintage);
    expect(matrix[4], closeTo(0.04, 0.0001));
    expect(matrix[9], closeTo(0.03, 0.0001));
    expect(matrix[14], closeTo(0.02, 0.0001));
  });

  test('noir is grayscale with contrast above 1', () {
    final matrix = buildFilterMatrix(preset: ImageFilterPreset.noir);
    // First row is the grayscale row scaled by the 1.4 contrast factor.
    expect(matrix[0], closeTo(0.2126 * 1.4, 0.0001));
    expect(matrix[4], closeTo((1 - 1.4) * 0.5, 0.0001));
  });

  test('warm boosts red and cools blue; cool does the opposite', () {
    final warm = buildFilterMatrix(preset: ImageFilterPreset.warm);
    final cool = buildFilterMatrix(preset: ImageFilterPreset.cool);
    expect(warm[0], closeTo(1.08, 0.0001));
    expect(warm[12], closeTo(0.92, 0.0001));
    expect(cool[0], closeTo(0.92, 0.0001));
    expect(cool[12], closeTo(1.08, 0.0001));
  });

  test('contrast slider scales around 0.5', () {
    final matrix = buildFilterMatrix(preset: ImageFilterPreset.none, contrast: 200);
    expect(matrix[0], 2.0);
    expect(matrix[4], closeTo(-0.5, 0.0001));
  });

  test('every preset returns a 20-value matrix with alpha row intact', () {
    for (final preset in ImageFilterPreset.values) {
      final matrix = buildFilterMatrix(preset: preset);
      expect(matrix, hasLength(20));
      expect(matrix.sublist(15), [0, 0, 0, 1, 0]);
    }
  });

  test('multiplyMatrix with identity leaves a matrix unchanged', () {
    final sepia = buildFilterMatrix(preset: ImageFilterPreset.sepia);
    final identity = buildFilterMatrix(preset: ImageFilterPreset.none);
    final result = multiplyMatrix(identity, sepia);
    for (var i = 0; i < 20; i++) {
      expect(result[i], closeTo(sepia[i], 0.0001));
    }
  });
}
