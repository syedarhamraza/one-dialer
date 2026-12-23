import 'dart:io';

/// Deletes [dir], again if needed: Windows refuses while the app still writes a file in it.
Future<void> deleteTempFolder(Directory dir) async {
  for (var tries = 0; dir.existsSync() && tries < 50; tries++) {
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }
}
