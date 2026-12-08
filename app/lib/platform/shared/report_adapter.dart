import 'package:videomilla/core/services/report_service.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

/// Implements [ReportService] over `POST /v1/report` (blueprint F119). A report works before any purchase.
class ReportAdapter implements ReportService {
  ReportAdapter(this._client);

  final WorkerClient _client;

  @override
  Future<void> submit(String kind, String ref) async {
    await _client.postJson('/report', <String, dynamic>{'kind': kind, 'ref': ref}, retries: 1);
  }
}
