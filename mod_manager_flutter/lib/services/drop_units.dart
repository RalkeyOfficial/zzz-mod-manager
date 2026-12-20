/// How a drop is split into the things the folders question is asked about (`docs/importing-mods.md` §1).
///
/// The question is about what came out of one archive, or one folder dragged in, never about the drop as a whole:
/// three archives that each hold one mod are three mods, and nobody is asked whether they are one.
library;

import 'dart:io';

import 'package:path/path.dart' as path;

import '../utils/directory_copy.dart';
import 'archive_service.dart';
import 'ini_parser_service.dart';
import 'shader_fixes/zzmi_layout.dart';

/// The mods [folder] holds when it is a container of several rather than one mod: each a subfolder with an `.ini`
/// ZZMI loads, at least two of them, and no such `.ini` beside them.
///
/// Where only one subfolder holds an `.ini`, it is looked through, so `Ellen/Ellen/Black/` and `Ellen/Ellen/White/`
/// are found from `Ellen/`, past a `Preview/` beside the inner `Ellen/` too. Null when [folder] is one mod: an `.ini`
/// at its top, a `ShaderFixes/` beside the subfolders (shared by them, so they load together), or fewer than two
/// subfolders with an `.ini`. A subfolder ZZMI skips (`DISABLED…`) is not one of the mods, since the author ships it
/// switched off, and hidden folders and macOS's `__MACOSX` are never mods. A folder that can't be read is one mod, as
/// it was before anyone looked inside.
Future<List<String>?> modsInside(String folder) async {
  try {
    var current = Directory(folder);
    // Deep enough for any real wrapper chain, and a stop for a folder that loops back on itself.
    for (var depth = 0; depth < 8; depth++) {
      final entries = await current.list(followLinks: false).toList();
      if (entries.whereType<File>().any((file) => IniParserService.isLoadedIni([path.basename(file.path)]))) {
        return null;
      }
      final folders = [
        for (final entry in entries.whereType<Directory>())
          if (!_isJunk(path.basename(entry.path))) entry,
      ];
      if (folders.any((dir) => path.basename(dir.path).toLowerCase() == 'shaderfixes')) return null;
      final mods = <String>[];
      for (final dir in folders) {
        if (isSkippedByZzmi(path.basename(dir.path))) continue;
        if ((await IniParserService.listLoadedIniFiles(dir.path)).isNotEmpty) mods.add(dir.path);
      }
      if (mods.length == 1) {
        current = Directory(mods.single);
        continue;
      }
      mods.sort((a, b) => path.basename(a).toLowerCase().compareTo(path.basename(b).toLowerCase()));
      return mods.length >= 2 ? mods : null;
    }
    return null;
  } on FileSystemException {
    return null;
  }
}

bool _isJunk(String name) => name.startsWith('.') || name.toLowerCase() == '__macosx';

/// The folder a One mod answer is laid out in, and the folders it is made of, each now a subfolder of it.
typedef CombinedLayout = ({String folder, List<String> parts});

/// Lays [folders] out as one mod in a new `zzz_archive_extract_*` directory, each as a subfolder named after it, as
/// `importCombinedMod` would lay them in the library: `Name`, then `Name (2)` for a second of the same name.
///
/// A folder unpacked from an archive is moved, since it is the app's scratch; a folder the user dragged in is copied
/// and left where it is. The returned folder is deleted with the other extractions.
Future<CombinedLayout> layOutCombined(List<String> folders) async {
  final root = await Directory.systemTemp.createTemp('zzz_archive_extract_');
  final folder = path.join(root.path, 'combined');
  await Directory(folder).create();
  final taken = <String>{};
  final parts = <String>[];
  for (final source in folders) {
    final base = path.basename(source);
    var name = base;
    for (var n = 2; !taken.add(name.toLowerCase()); n++) {
      name = '$base ($n)';
    }
    final target = path.join(folder, name);
    if (ArchiveService.isExtracted(source)) {
      try {
        await Directory(source).rename(target);
      } on FileSystemException {
        // Another filesystem: copy, and the extraction's cleanup takes the original.
        await copyDirectory(Directory(source), Directory(target));
      }
    } else {
      await copyDirectory(Directory(source), Directory(target));
    }
    parts.add(target);
  }
  return (folder: folder, parts: parts);
}
