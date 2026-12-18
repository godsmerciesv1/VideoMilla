import 'package:videomilla/core/services/project_store.dart';

/// Attempt numbers for request keys. Every action the person starts (make a picture, make it again) takes the next
/// number, so a finished or refused job is never mistaken for the new one, while a resumed job keeps its own key.
/// The counter is saved before the job is queued, so a crash can skip a number but never reuse one.
class JobAttempts {
  JobAttempts(this._store);

  final ProjectStore _store;

  /// Returns the next attempt number for [name] and saves it.
  Future<int> next(String name) async {
    final key = 'attempt:$name';
    final current = int.tryParse(await _store.readMeta(key) ?? '') ?? 0;
    await _store.writeMeta(key, '${current + 1}');
    return current;
  }
}

/// The project a request key belongs to: keys are `<projectId>:<shotId>:<kind>:<attempt>` and a project id has no
/// colon, so a resumed job can find its project without any screen being open.
String projectIdOfKey(String key) => key.split(':').first;

/// The attempt number at the end of a request key (`<projectId>:<shotId>:<kind>:<attempt>`), or 0.
int attemptOfKey(String key) => int.tryParse(key.split(':').last) ?? 0;
