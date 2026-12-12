import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/departure_reminder.dart';

/// Lưu cấu hình và dữ liệu tối thiểu cho nhắc lịch khởi hành trong SQLite.
/// Tách biệt theo `(user_id, itinerary_item_id)` để đổi tài khoản không bị trộn nhắc.
class ReminderLocalDb {
  ReminderLocalDb({
    DatabaseFactory? databaseFactoryOverride,
    this.dbPathOverride,
  }) : _databaseFactory = databaseFactoryOverride ?? databaseFactory;

  static const int schemaVersion = 1;
  static const String tableName = 'thien_departure_reminders';

  final DatabaseFactory _databaseFactory;
  final String? dbPathOverride;
  Database? _db;

  Future<Database> _open() async {
    if (_db != null && _db!.isOpen) {
      return _db!;
    }
    final dbPath =
        dbPathOverride ??
        p.join(await getDatabasesPath(), 'cmp177_thien_reminders.db');

    _db = await _databaseFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onCreate: (db, version) async {
          await _createSchemaV1(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 1) {
            await _createSchemaV1(db);
          }
        },
      ),
    );
    return _db!;
  }

  Future<void> _createSchemaV1(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableName (
        user_id INTEGER NOT NULL,
        itinerary_item_id TEXT NOT NULL,
        group_id INTEGER NOT NULL,
        group_name TEXT NOT NULL,
        title TEXT NOT NULL,
        departure_at_utc TEXT NOT NULL,
        meeting_point TEXT,
        enabled INTEGER NOT NULL DEFAULT 1,
        lead_minutes INTEGER NOT NULL DEFAULT 30,
        notification_id INTEGER NOT NULL,
        is_cancelled INTEGER NOT NULL DEFAULT 0,
        last_synced_at_utc TEXT NOT NULL,
        last_scheduled_at_utc TEXT,
        PRIMARY KEY (user_id, itinerary_item_id)
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_thien_reminders_user_group
      ON $tableName (user_id, group_id)
    ''');
  }

  /// Tạo ID thông báo cục bộ ổn định (31-bit dương) từ userId + itineraryItemId
  /// để cập nhật hoặc hủy đúng nhắc trên Android.
  static int buildStableNotificationId(int userId, String itineraryItemId) {
    const int fnvOffset = 0x811c9dc5;
    const int fnvPrime = 0x01000193;
    var hash = fnvOffset;
    final key = '$userId::$itineraryItemId';
    for (final unit in key.codeUnits) {
      hash ^= unit;
      hash = (hash * fnvPrime) & 0x7fffffff;
    }
    return hash == 0 ? 1 : hash;
  }

  Future<List<DepartureReminderRecord>> getRemindersForUser(int userId) async {
    final db = await _open();
    final rows = await db.query(
      tableName,
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'departure_at_utc ASC',
    );
    return rows.map(DepartureReminderRecord.fromSqlMap).toList();
  }

  Future<DepartureReminderRecord?> getReminder(
    int userId,
    String itineraryItemId,
  ) async {
    final db = await _open();
    final rows = await db.query(
      tableName,
      where: 'user_id = ? AND itinerary_item_id = ?',
      whereArgs: [userId, itineraryItemId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return DepartureReminderRecord.fromSqlMap(rows.first);
  }

  Future<void> upsertReminder(DepartureReminderRecord record) async {
    final db = await _open();
    await db.insert(
      tableName,
      record.toSqlMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteReminder(int userId, String itineraryItemId) async {
    final db = await _open();
    await db.delete(
      tableName,
      where: 'user_id = ? AND itinerary_item_id = ?',
      whereArgs: [userId, itineraryItemId],
    );
  }

  Future<void> deleteAllForUser(int userId) async {
    final db = await _open();
    await db.delete(tableName, where: 'user_id = ?', whereArgs: [userId]);
  }

  Future<void> close() async {
    if (_db != null && _db!.isOpen) {
      await _db!.close();
    }
    _db = null;
  }
}
