import 'package:flutter/foundation.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

class DBHelper {
  DBHelper._internal();
  static final DBHelper instance = DBHelper._internal();

  static Database? _database;
  static Future<Database>? _databaseFuture;

  Future<Database> get database async {
    if (_database != null) return _database!;
    _databaseFuture ??= _initDatabase();
    try {
      return _database = await _databaseFuture!;
    } catch (_) {
      _databaseFuture = null;
      rethrow;
    }
  }

  /// Closes and forgets the cached connection so a test can open a fresh
  /// database. Test-only — production keeps a single long-lived connection.
  @visibleForTesting
  static Future<void> resetForTest() async {
    await _database?.close();
    _database = null;
    _databaseFuture = null;
  }

  /// Database filename. Overridable so each test file can own a private
  /// database.
  ///
  /// `flutter test` runs test *files* concurrently in separate isolates, but
  /// they share one temp directory — so every file that opened the default name
  /// was contending for the same SQLite file, and whichever lost the race died
  /// with "database is locked". Pointing each file at its own name removes the
  /// contention entirely rather than trying to serialise the runs.
  @visibleForTesting
  static String databaseFileName = 'attendease.db';

  Future<Database> _initDatabase() async {
    if (kIsWeb) {
      // Use web factory for sqflite on the web
      var factory = databaseFactoryFfiWeb;
      return await factory.openDatabase(
        databaseFileName,
        options: OpenDatabaseOptions(
          version: 9,
          onConfigure: _onConfigure,
          onCreate: _onCreate,
          onUpgrade: _onUpgrade,
        ),
      );
    }

    final dbPath = await getDatabasesPath();
    final path = join(dbPath, databaseFileName);

    return await openDatabase(
      path,
      version: 9,
      onConfigure: _onConfigure,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
  }

  // ✅ SAFELY ADD THE SEMESTER COLUMN TO EXISTING DATABASES
  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 3) {
      await db.execute(
        'ALTER TABLE subjects ADD COLUMN semester INTEGER NOT NULL DEFAULT 1',
      );
    }
    if (oldVersion < 4) {
      // Rebuild attendance_records to allow 'NU' in the status CHECK constraint
      await db.execute('ALTER TABLE attendance_records RENAME TO _ar_old');
      await db.execute('''
        CREATE TABLE attendance_records (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          timetable_entry_id INTEGER NOT NULL,
          date TEXT NOT NULL,
          status TEXT CHECK(status IN ('P','A','NU')) NOT NULL,
          UNIQUE(timetable_entry_id, date),
          FOREIGN KEY (timetable_entry_id)
            REFERENCES timetable(id)
            ON DELETE CASCADE
        )
      ''');
      await db.execute('''
        INSERT INTO attendance_records (id, timetable_entry_id, date, status)
        SELECT id, timetable_entry_id, date, status FROM _ar_old
      ''');
      await db.execute('DROP TABLE _ar_old');
    }
    if (oldVersion < 5) {
      await db.execute(
        "ALTER TABLE attendance_records ADD COLUMN source TEXT NOT NULL DEFAULT 'pdf'",
      );
    }
    if (oldVersion < 6) {
      // Track the original PDF-reported status for each record. "Manual" is
      // derived as (status != original_status), so editing a value back to
      // what the PDF said clears the tag automatically, and only records the
      // PDF reported as NU can be reverted to NU.
      await db.execute(
        'ALTER TABLE attendance_records ADD COLUMN original_status TEXT',
      );
      // Backfill: existing rows are treated as un-edited (baseline = current).
      await db.execute(
        'UPDATE attendance_records SET original_status = status WHERE original_status IS NULL',
      );
    }
    if (oldVersion < 7) {
      await db.execute('''
        CREATE TABLE imported_report_dates (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          semester INTEGER NOT NULL,
          date TEXT NOT NULL,
          UNIQUE(semester, date)
        )
      ''');
      await db.execute('''
        INSERT OR IGNORE INTO imported_report_dates (semester, date)
        SELECT DISTINCT s.semester, substr(a.date, 1, 10)
        FROM attendance_records a
        INNER JOIN timetable t ON a.timetable_entry_id = t.id
        INNER JOIN subjects s ON t.subject_id = s.id
        WHERE a.source = 'pdf'
          AND a.date NOT LIKE 'pad_%'
          AND length(a.date) >= 10
      ''');
    }
    if (oldVersion < 8) {
      // NC is a real planned lecture that was not conducted. It is distinct
      // from NU (conducted, but attendance has not been updated).
      await db.execute('ALTER TABLE attendance_records RENAME TO _ar_v7');
      await db.execute('''
        CREATE TABLE attendance_records (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          timetable_entry_id INTEGER NOT NULL,
          date TEXT NOT NULL,
          status TEXT CHECK(status IN ('P','A','NU','NC')) NOT NULL,
          source TEXT NOT NULL DEFAULT 'pdf',
          original_status TEXT,
          UNIQUE(timetable_entry_id, date),
          FOREIGN KEY (timetable_entry_id)
            REFERENCES timetable(id)
            ON DELETE CASCADE
        )
      ''');
      await db.execute('''
        INSERT INTO attendance_records
          (id, timetable_entry_id, date, status, source, original_status)
        SELECT id, timetable_entry_id, date, status, source, original_status
        FROM _ar_v7
      ''');
      await db.execute('DROP TABLE _ar_v7');
    }
    if (oldVersion < 9) {
      await db.execute(
        'ALTER TABLE attendance_records ADD COLUMN lecture_time TEXT',
      );
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    // 1️⃣ SUBJECTS (NOW WITH SEMESTER)
    await db.execute('''
      CREATE TABLE subjects (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        required_percent REAL NOT NULL,
        semester INTEGER NOT NULL DEFAULT 1 
      )
    ''');

    // 2️⃣ TIMETABLE (LECTURES)
    await db.execute('''
      CREATE TABLE timetable (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        day_of_week INTEGER NOT NULL,
        subject_id INTEGER NOT NULL,
        lecture_order INTEGER NOT NULL,
        FOREIGN KEY (subject_id) REFERENCES subjects(id) ON DELETE CASCADE
      )
    ''');

    // 3️⃣ ATTENDANCE
    await db.execute('''
      CREATE TABLE attendance_records (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        timetable_entry_id INTEGER NOT NULL,
        date TEXT NOT NULL,
        status TEXT CHECK(status IN ('P','A','NU','NC')) NOT NULL,
        source TEXT NOT NULL DEFAULT 'pdf',
        original_status TEXT,
        lecture_time TEXT,
        UNIQUE(timetable_entry_id, date),
        FOREIGN KEY (timetable_entry_id)
          REFERENCES timetable(id)
          ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE imported_report_dates (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        semester INTEGER NOT NULL,
        date TEXT NOT NULL,
        UNIQUE(semester, date)
      )
    ''');
  }
}
