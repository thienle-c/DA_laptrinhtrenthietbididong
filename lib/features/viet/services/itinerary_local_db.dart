import 'dart:convert';

import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

import '../models/itinerary.dart';

/// One transaction replaces a roster and its server timestamp together.
class ItineraryLocalDb {
  ItineraryLocalDb({this.factory, String? databasePath}) : _file = databasePath;

  final DatabaseFactory? factory;
  final String? _file;
  Future<Database>? _opening;
  Future<Database> get _database =>
      _opening ??= _open(factory ?? databaseFactory, _file);
  static const _metadata = 'itinerary_sync_metadata';
  static const _items = 'cached_itinerary_items';

  static Future<Database> _open(DatabaseFactory factory, String? file) async {
    return factory.openDatabase(
      file ?? path.join(await factory.getDatabasesPath(), 'cmp177_viet.db'),
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE $_metadata (
              server TEXT NOT NULL, user_id INTEGER NOT NULL, group_id INTEGER NOT NULL,
              group_name TEXT NOT NULL, last_synced_at TEXT NOT NULL,
              PRIMARY KEY (server, user_id, group_id)
            )''');
          await db.execute('''
            CREATE TABLE $_items (
              server TEXT NOT NULL, user_id INTEGER NOT NULL, group_id INTEGER NOT NULL,
              item_id INTEGER NOT NULL, position INTEGER NOT NULL, payload TEXT NOT NULL,
              PRIMARY KEY (server, user_id, group_id, item_id),
              FOREIGN KEY (server, user_id, group_id)
                REFERENCES $_metadata (server, user_id, group_id) ON DELETE CASCADE
            )''');
        },
      ),
    );
  }

  static const _accountWhere = 'server = ? AND user_id = ?';
  static const _groupWhere = '$_accountWhere AND group_id = ?';

  Future<ItinerarySnapshot?> read(ItineraryAccount account, int groupId) async {
    final db = await _database;
    return db.transaction((tx) async {
      final args = [account.server, account.userId, groupId];
      final meta = await tx.query(
        _metadata,
        where: _groupWhere,
        whereArgs: args,
      );
      if (meta.isEmpty) return null;
      final rows = await tx.query(
        _items,
        where: _groupWhere,
        whereArgs: args,
        orderBy: 'position',
      );
      return ItinerarySnapshot(
        groupId: groupId,
        groupName: meta.single['group_name'] as String,
        items: rows
            .map(
              (row) => ItineraryItem.fromJson(
                jsonDecode(row['payload'] as String) as Map<String, dynamic>,
              ),
            )
            .toList(growable: false),
        serverTimeUtc: DateTime.parse(meta.single['last_synced_at'] as String),
      );
    });
  }

  Future<Map<int, String>> groups(ItineraryAccount account) async {
    final db = await _database;
    final rows = await db.query(
      _metadata,
      where: _accountWhere,
      whereArgs: [account.server, account.userId],
      orderBy: 'group_name, group_id',
    );
    return {
      for (final row in rows)
        row['group_id'] as int: row['group_name'] as String,
    };
  }

  Future<void> write(
    ItineraryAccount account,
    ItinerarySnapshot snapshot, {
    required bool download,
  }) async {
    final db = await _database;
    await db.transaction((tx) async {
      final key = {
        'server': account.server,
        'user_id': account.userId,
        'group_id': snapshot.groupId,
      };
      final args = key.values.toList();
      final old = await tx.query(
        _metadata,
        where: _groupWhere,
        whereArgs: args,
      );
      if ((!download && old.isEmpty) ||
          (old.isNotEmpty &&
              DateTime.parse(old.single['last_synced_at'] as String)
                  .isAfter(snapshot.serverTimeUtc))) {
        return;
      }
      await tx.delete(_metadata, where: _groupWhere, whereArgs: args);
      await tx.insert(_metadata, {
        ...key,
        'group_name': snapshot.groupName,
        'last_synced_at': snapshot.serverTimeUtc.toIso8601String(),
      });
      final batch = tx.batch();
      for (final (index, item) in snapshot.items.indexed) {
        if (item.groupId != snapshot.groupId) {
          throw const FormatException('Itinerary item group mismatch');
        }
        batch.insert(_items, {
          ...key,
          'item_id': item.id,
          'position': index,
          'payload': jsonEncode(item.toJson()),
        });
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> remove(ItineraryAccount account, {int? groupId}) async {
    final db = await _database;
    await db.delete(
      _metadata,
      where: groupId == null ? _accountWhere : _groupWhere,
      whereArgs: [account.server, account.userId, ?groupId],
    );
  }

  Future<void> close() async => (await _opening)?.close();
}
