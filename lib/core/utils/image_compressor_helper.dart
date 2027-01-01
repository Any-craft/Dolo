import 'dart:io';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

class ImageCompressorHelper {
  ImageCompressorHelper._();

  /// Strict DOLO receipt storage cap: strictly under 150 KB.
  static const int maxBytes = 150 * 1024;

  static const List<({int dimension, int quality})> _compressionSteps = [
    (dimension: 1024, quality: 65),
    (dimension: 800, quality: 50),
    (dimension: 640, quality: 40),
    (dimension: 480, quality: 30),
    (dimension: 360, quality: 20),
  ];

  static final ImagePicker _picker = ImagePicker();

  /// Pick an image from Camera or Gallery and compress strictly to <150 KB.
  /// Returns null if the user cancels or if compression cannot fit under
  /// [maxBytes] (never falls back to returning the raw uncompressed file).
  static Future<String?> pickAndCompressImage({required ImageSource source}) async {
    try {
      final XFile? pickedFile = await _picker.pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );

      if (pickedFile == null) return null;

      final appDir = await getApplicationDocumentsDirectory();
      final receiptsDir = Directory(p.join(appDir.path, 'receipts'));
      if (!await receiptsDir.exists()) {
        await receiptsDir.create(recursive: true);
      }

      final baseName = 'receipt_${const Uuid().v4()}';
      final createdTempPaths = <String>{};
      String? acceptedPath;

      try {
        for (var i = 0; i < _compressionSteps.length; i++) {
          final step = _compressionSteps[i];
          final attemptPath = p.join(receiptsDir.path, '${baseName}_$i.jpg');

          final XFile? compressedFile = await FlutterImageCompress.compressAndGetFile(
            pickedFile.path,
            attemptPath,
            quality: step.quality,
            minWidth: step.dimension,
            minHeight: step.dimension,
          );

          if (compressedFile == null) {
            await _safeDelete(attemptPath);
            continue;
          }

          createdTempPaths.add(compressedFile.path);
          final file = File(compressedFile.path);
          if (await file.exists() && await file.length() < maxBytes) {
            final finalPath = p.join(receiptsDir.path, '$baseName.jpg');
            if (compressedFile.path != finalPath) {
              await file.rename(finalPath);
              createdTempPaths.remove(compressedFile.path);
              acceptedPath = finalPath;
            } else {
              createdTempPaths.remove(compressedFile.path);
              acceptedPath = compressedFile.path;
            }
            return acceptedPath;
          }
        }
        return null;
      } finally {
        for (final tempPath in createdTempPaths) {
          if (tempPath != acceptedPath) {
            await _safeDelete(tempPath);
          }
        }
      }
    } catch (_) {
      // In tests or headless environments fallback safely
      return null;
    }
  }

  static Future<void> _safeDelete(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}
