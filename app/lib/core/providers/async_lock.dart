/// Runs actions one after another. Several jobs can finish at the same moment, and each one reads a saved list,
/// changes one item and writes the list back; without this they would overwrite each other.
class AsyncLock {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then((_) {}, onError: (_) {});
    return next;
  }
}
