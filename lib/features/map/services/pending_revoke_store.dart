import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Lưu cục bộ duy nhất cờ yêu cầu tắt chia sẻ đang chờ xác nhận từ máy chủ
/// theo đúng cặp `(userId, groupId)`. Tuyệt đối KHÔNG lưu tọa độ GPS vào SQLite.
abstract class PendingRevokeStore {
  Future<bool> hasPendingRevoke({required int userId, required int groupId});

  Future<void> markPendingRevoke({required int userId, required int groupId});

  Future<void> clearPendingRevoke({required int userId, required int groupId});
}

/// Triển khai trong bộ nhớ phục vụ kiểm thử đơn vị/widget.
class InMemoryPendingRevokeStore implements PendingRevokeStore {
  final Set<String> _keys = <String>{};

  String _key(int userId, int groupId) => '$userId:$groupId';

  @override
  Future<bool> hasPendingRevoke({
    required int userId,
    required int groupId,
  }) async {
    return _keys.contains(_key(userId, groupId));
  }

  @override
  Future<void> markPendingRevoke({
    required int userId,
    required int groupId,
  }) async {
    _keys.add(_key(userId, groupId));
  }

  @override
  Future<void> clearPendingRevoke({
    required int userId,
    required int groupId,
  }) async {
    _keys.remove(_key(userId, groupId));
  }
}

/// Triển khai SQLite cục bộ chỉ lưu cờ `(user_id, group_id)` cho yêu cầu thu hồi chia sẻ đang chờ.
class SqlitePendingRevokeStore implements PendingRevokeStore {
  SqlitePendingRevokeStore({DatabaseFactory? databaseFactoryOverride})
    : _factoryOverride = databaseFactoryOverride;

  static const String _dbName = 'cmp177_location_pending_revokes.db';
  static const String _table = 'pending_location_revokes';

  final DatabaseFactory? _factoryOverride;
  Database? _db;

  Future<Database> _open() async {
    final existing = _db;
    if (existing != null && existing.isOpen) {
      return existing;
    }

    final factory = _factoryOverride ?? databaseFactory;
    final dir = await factory.getDatabasesPath();
    final dbPath = p.join(dir, _dbName);

    final db = await factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE $_table (
              user_id INTEGER NOT NULL,
              group_id INTEGER NOT NULL,
              created_at_utc TEXT NOT NULL,
              PRIMARY KEY (user_id, group_id)
            )
          ''');
        },
      ),
    );
    _db = db;
    return db;
  }

  @override
  Future<bool> hasPendingRevoke({
    required int userId,
    required int groupId,
  }) async {
    final db = await _open();
    final rows = await db.query(
      _table,
      columns: ['group_id'],
      where: 'user_id = ? AND group_id = ?',
      whereArgs: [userId, groupId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  @override
  Future<void> markPendingRevoke({
    required int userId,
    required int groupId,
  }) async {
    final db = await _open();
    await db.insert(_table, {
      'user_id': userId,
      'group_id': groupId,
      'created_at_utc': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> clearPendingRevoke({
    required int userId,
    required int groupId,
  }) async {
    final db = await _open();
    await db.delete(
      _table,
      where: 'user_id = ? AND group_id = ?',
      whereArgs: [userId, groupId],
    );
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    if (db != null && db.isOpen) {
      await db.close();
    }
  }
}
