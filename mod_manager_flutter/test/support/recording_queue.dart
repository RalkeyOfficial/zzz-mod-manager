import 'package:mod_manager_flutter/services/download/download_job.dart';
import 'package:mod_manager_flutter/services/download/download_request.dart';
import 'package:mod_manager_flutter/services/download/update_job.dart';

import 'seeded_queue.dart';

/// A queue that keeps what each press asked for and starts nothing, so no transfer leaves the test.
/// It answers a job for the picks of the mods in [adds] and, for the rest, nothing for the reason [reasons] gives
/// their mod, or [notAdded] when it gives none.
class RecordingQueue extends SeededQueue {
  RecordingQueue({this.adds = const {}, this.notAdded = UpdateNotAdded.inRun, this.reasons = const {}})
      : super(const []);

  final Set<String> adds;
  final UpdateNotAdded notAdded;

  /// Why a pick added nothing, by the folder id of its mod.
  final Map<String, UpdateNotAdded> reasons;
  final List<List<UpdateEnqueue>> pressed = [];

  @override
  List<UpdatePressed> enqueueUpdates(List<UpdateEnqueue> presses) {
    pressed.add(presses);
    return [
      for (final (i, press) in presses.indexed)
        adds.contains(press.task.primary.modId)
            ? (
                job: DownloadJob(
                  seq: i + 1,
                  request: DownloadRequest(url: Uri.parse('https://gamebanana.com/dl/${press.file.idRow}')),
                  intent: DownloadIntent.update,
                  subject: press.subject,
                  file: press.file,
                  update: press.task,
                ),
                notAdded: null,
              )
            : (job: null, notAdded: reasons[press.task.primary.modId] ?? notAdded),
    ];
  }
}
