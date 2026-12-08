import 'dart:io';

/// Writes [contents] to `<target>.tmp`, flushed, and renames it over [target], so a write killed or failing part-way leaves the previous file whole.
/// The temporary file is deleted when the write or the rename throws, and the error is rethrown.
Future<void> writeFileReplacing(File target, String contents) async {
  final temp = File('${target.path}.tmp');
  try {
    await temp.writeAsString(contents, flush: true);
    await temp.rename(target.path);
  } catch (_) {
    try {
      if (await temp.exists()) await temp.delete();
    } catch (_) {
      // The next write writes over it.
    }
    rethrow;
  }
}
