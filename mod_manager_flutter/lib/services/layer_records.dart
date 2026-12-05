import 'dart:io';

import '../models/mod_metadata.dart';
import '../models/mod_origin.dart';
import '../models/origin_enums.dart';
import 'layer_moves.dart';
import 'log/logger.dart';
import 'mod_metadata_service.dart';

final Logger _log = Logger('metadata');

/// **The record a write that moves files plans against**, made ready before the write's snapshot.
///
/// Every plan addresses layers by uid and reads roles as relative to the base (`layer_moves.dart`), so a record the
/// scan has not brought into line yet, or one a hand edit or an older build left, is brought into line here first and
/// saved. Built like `ModUid`, over the folder's own sidecar, and like it needs no library configured.
class LayerRecords {
  LayerRecords({ModMetadataService? service}) : _sidecars = service ?? ModMetadataService();

  final ModMetadataService _sidecars;

  /// [modFolder]'s origin as it is on disk now, with every layer named and every patch's roles relative to the base,
  /// saved when either changed.
  ///
  /// [underPatch] is for a patch about to go on top: a folder with no layer gains an unnamed base first, so the files
  /// the patch writes over have a layer to be kept under. `(origin: null)` for a folder with no origin block that
  /// needs none; null when the sidecar could not be written, which stops the write as a missing mod uid does.
  Future<({ModOrigin? origin})?> ready(Directory modFolder, {bool underPatch = false}) async {
    try {
      return await lockSidecar(modFolder.path, () async {
        final metadata = await _sidecars.read(modFolder.path);
        final current = metadata?.origin;
        final next = _inLine(current, underPatch: underPatch);
        if (next == null || identical(next, current)) return (origin: current);
        if (await _sidecars.write(modFolder.path, (metadata ?? const ModMetadata()).withOrigin(next))) {
          return (origin: next);
        }
        _log.warning('could not name the layers of a mod before a write', fields: {'mod': modFolder.path});
        return null;
      });
    } catch (e) {
      _log.warning('could not name the layers of a mod before a write', error: e, fields: {'mod': modFolder.path});
      return null;
    }
  }

  static ModOrigin? _inLine(ModOrigin? origin, {required bool underPatch}) {
    var next = origin;
    if (underPatch && (next == null || next.downloads.isEmpty)) {
      next = (next ?? const ModOrigin(provenance: OriginProvenance.importedFolder)).withBase((base) => base);
    }
    if (next == null) return null;
    return withLayersInLine(next);
  }
}
