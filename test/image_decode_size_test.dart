import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/widgets/universal_image.dart';

void main() {
  group('fitDecodeSize', () {
    test('halaman manga biasa hanya dibatasi lebarnya', () {
      final size = fitDecodeSize(
        1000,
        1450,
        targetWidth: 200,
        targetHeight: 1600,
      );
      expect(size, (width: 200, height: 290));
    });

    test('strip webtoon yang sangat panjang dibatasi tingginya', () {
      final size = fitDecodeSize(
        720,
        15000,
        targetWidth: 200,
        targetHeight: 1600,
      );
      expect(size!.height, 1600);
      expect(size.width, 77);
    });

    test('gambar yang sudah kecil tidak diperbesar', () {
      expect(
        fitDecodeSize(120, 180, targetWidth: 200, targetHeight: 1600),
        isNull,
      );
    });

    test('tanpa batas atau ukuran tidak valid tidak di-resize', () {
      expect(fitDecodeSize(1000, 1000), isNull);
      expect(fitDecodeSize(0, 100, targetWidth: 50), isNull);
    });

    test('hanya lebar mengikuti rasio aspek', () {
      expect(fitDecodeSize(800, 1200, targetWidth: 400), (
        width: 400,
        height: 600,
      ));
    });
  });
}
