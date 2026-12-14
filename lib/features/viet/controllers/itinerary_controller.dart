import 'package:flutter/foundation.dart';

import '../../thien/services/thien_api_exception.dart';
import '../models/itinerary.dart';
import '../repositories/itinerary_repository.dart';

class ItineraryController extends ChangeNotifier {
  ItineraryController({required this.repository, required this.groupId});

  final ItineraryRepository repository;
  final int groupId;
  ItineraryViewData? data;
  String? error;
  bool busy = false;
  bool _disposed = false;

  Future<void> refresh({bool download = false}) async {
    if (busy) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      data = await repository.load(groupId, download: download);
    } on ThienApiException catch (exception) {
      if (exception.kind != ThienApiErrorKind.network || !download) data = null;
      error = exception.message;
    } catch (_) {
      if (!download) data = null;
      error = 'Không thể tải hoặc lưu lịch trình. Vui lòng thử lại.';
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> removeDownload() async {
    if (busy) return;
    busy = true;
    notifyListeners();
    try {
      await repository.remove(groupId);
      final previous = data;
      if (previous != null) {
        data = (snapshot: previous.offline ? null : previous.snapshot,
            savedAt: null, offline: previous.offline);
      }
      error = null;
    } catch (_) {
      error = 'Không thể xóa bản tải. Vui lòng thử lại.';
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<ItineraryItem?> detail(int id) => repository.detail(groupId, id);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
