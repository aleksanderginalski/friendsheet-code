import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/backup/age/age.dart';
import 'package:friendsheet/backup/backup_archive.dart';
import 'package:friendsheet/backup/backup_history.dart';
import 'package:friendsheet/backup/tar_reader.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:sqlite3/sqlite3.dart';

import '../support/backup_fakes.dart';
import '../support/database_helpers.dart';
import '../support/fake_copy.dart';

// ISSUE-006, format v1 (vault 04_ARCHITECTURE/backup-format.md): age(gzip(tar)) with friendsheet.db, the day states,
// media/ and the manifest last; every number in the manifest checked against the files themselves. Made-up data.
void main() {
  late Directory tmp;
  late X25519Identity identity;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('friendsheet_archive_');
    identity = X25519Identity.generate();
  });
  tearDown(() => tmp.delete(recursive: true));

  /// A snapshot of [db] in [name] under tmp.
  Future<File> snapshotOf(FriendsheetDatabase db, String name) async {
    final File file = File('${tmp.path}/$name');
    await db.customStatement('VACUUM INTO ?', [file.path]);
    return file;
  }

  Future<DataState> stateOf(File file) async {
    final Database raw = sqlite3.open(file.path, mode: OpenMode.readOnly);
    final ReadOnlyDatabase db = ReadOnlyDatabase(
      NativeDatabase.opened(raw),
      raw.userVersion,
    );
    try {
      return await readDataState(db, mediaDir: Directory('${tmp.path}/media'));
    } finally {
      await db.close();
    }
  }

  test(
    'the layers, the order of the files, and a manifest that agrees with every file',
    () async {
      final FriendsheetDatabase db = memoryDatabase();
      addTearDown(db.close);
      expect((await importCopy(db, fakeCopy())).imported, isTrue);
      final File early = await snapshotOf(db, 'wczesny.db');
      await db.customStatement(
        "UPDATE meetings SET name = 'Testowa zmiana' WHERE id = 1",
      );
      final File snapshot = await snapshotOf(db, 'migawka.db');
      final BackupHistory history = BackupHistory(
        Directory('${tmp.path}/history'),
      );
      await history.record(early, '2026-12-13');
      await history.record(snapshot, '2026-12-15');

      final File output = File('${tmp.path}/kopia.age');
      final DateTime createdAt = DateTime.utc(2026, 12, 15, 12);
      final BackupManifest written = await writeEncryptedBackup(
        snapshot: snapshot,
        days: history.states(),
        mediaDir: Directory('${tmp.path}/media'),
        recipient: identity.recipient,
        output: output,
        createdAt: createdAt,
      );

      // age v1, binary, to one X25519 recipient.
      final String header = latin1.decode(
        output.readAsBytesSync().take(40).toList(),
      );
      expect(header, startsWith('age-encryption.org/v1\n-> X25519 '));
      // Inside age: gzip (magic 1f 8b).
      final List<int> inner = [];
      await for (final List<int> c in ageDecrypt(output.openRead(), [
        identity,
      ])) {
        inner.addAll(c);
      }
      expect(inner.take(2), [0x1f, 0x8b]);

      final Directory opened = Directory('${tmp.path}/otwarta');
      final List<TarEntry> entries = await openBackupFile(
        output,
        identity,
        opened,
      );
      expect(entries.map((e) => e.path), [
        'friendsheet.db',
        'history/2026-12-13.db',
        'history/2026-12-15.db',
        'manifest.json',
      ]);

      final BackupManifest manifest = manifestIn(opened);
      expect(manifest.toJson(), written.toJson());
      expect(manifest.formatVersion, 1);
      expect(manifest.createdAt, createdAt);
      expect(
        manifest.files.map((f) => f.path),
        entries.map((e) => e.path).take(3),
      );
      for (final BackupFileEntry f in manifest.files) {
        final File file = File('${opened.path}/${f.path}');
        expect(file.lengthSync(), f.size, reason: f.path);
        expect(sha256.convert(file.readAsBytesSync()).toString(), f.sha256);
      }

      final DataState current = await stateOf(
        File('${opened.path}/friendsheet.db'),
      );
      expect(manifest.dataFingerprint, current.fingerprint);
      expect(manifest.recordCounts, current.rowCounts);
      expect(manifest.schemaVersion, FriendsheetDatabase.currentSchemaVersion);
      expect(manifest.dataFingerprint, await fingerprintOf(db));

      expect(manifest.history.map((d) => d.day), ['2026-12-13', '2026-12-15']);
      for (final BackupDayEntry d in manifest.history) {
        final DataState s = await stateOf(File('${opened.path}/${d.path}'));
        expect(d.dataFingerprint, s.fingerprint, reason: d.day);
        expect(d.schemaVersion, s.schemaVersion, reason: d.day);
      }
      expect(
        manifest.history.first.dataFingerprint,
        isNot(manifest.history.last.dataFingerprint),
        reason: 'the two days hold different data',
      );
      expect(manifest.history.last.dataFingerprint, manifest.dataFingerprint);
    },
  );

  test('the snapshot and the day states are only read', () async {
    final FriendsheetDatabase db = memoryDatabase();
    addTearDown(db.close);
    expect((await importCopy(db, fakeCopy())).imported, isTrue);
    final File snapshot = await snapshotOf(db, 'migawka.db');
    final BackupHistory history = BackupHistory(
      Directory('${tmp.path}/history'),
    );
    await history.record(snapshot, '2026-12-15');
    String sum(File f) => sha256.convert(f.readAsBytesSync()).toString();
    final String before = sum(snapshot);
    final String dayBefore = sum(history.states().single.file);
    await writeEncryptedBackup(
      snapshot: snapshot,
      days: history.states(),
      mediaDir: Directory('${tmp.path}/media'),
      recipient: identity.recipient,
      output: File('${tmp.path}/kopia.age'),
      createdAt: DateTime.utc(2026, 12, 15),
    );
    expect(sum(snapshot), before);
    expect(sum(history.states().single.file), dayBefore);
  });

  test(
    'a day state at another schema version is read as it is — never migrated — and keeps its version',
    () async {
      final FriendsheetDatabase db = memoryDatabase();
      addTearDown(db.close);
      expect((await importCopy(db, fakeCopy())).imported, isTrue);
      final File old = await snapshotOf(db, 'stary.db');
      final Database raw = sqlite3.open(old.path);
      raw.userVersion =
          7; // a version other than the app's: opened with the app's class it would migrate
      raw.close();
      final String sumBefore = sha256.convert(old.readAsBytesSync()).toString();
      final File snapshot = await snapshotOf(db, 'migawka.db');
      final BackupHistory history = BackupHistory(
        Directory('${tmp.path}/history'),
      );
      await history.record(old, '2026-12-01');
      final BackupManifest manifest = await writeEncryptedBackup(
        snapshot: snapshot,
        days: history.states(),
        mediaDir: Directory('${tmp.path}/media'),
        recipient: identity.recipient,
        output: File('${tmp.path}/kopia.age'),
        createdAt: DateTime.utc(2026, 12, 15),
      );
      expect(manifest.history.single.schemaVersion, 7);
      expect(sha256.convert(old.readAsBytesSync()).toString(), sumBefore);
    },
  );

  test(
    'a photo name outside the safe set: a Polish message, no file',
    () async {
      final FriendsheetDatabase db = memoryDatabase();
      addTearDown(db.close);
      final File snapshot = await snapshotOf(db, 'migawka.db');
      final Directory media = Directory('${tmp.path}/media')..createSync();
      File('${media.path}/zdjęcie z ogonkiem.jpg').writeAsBytesSync([1, 2, 3]);
      await expectLater(
        writeEncryptedBackup(
          snapshot: snapshot,
          days: const [],
          mediaDir: media,
          recipient: identity.recipient,
          output: File('${tmp.path}/kopia.age'),
          createdAt: DateTime.utc(2026, 12, 15),
        ),
        throwsA(
          isA<BackupException>().having(
            (e) => e.message,
            'message',
            'Nazwa pliku zdjęcia nie mieści się w formacie kopii.',
          ),
        ),
      );
    },
  );

  test(
    'photos go under media/, ordered by path, and count in the fingerprints',
    () async {
      final FriendsheetDatabase db = memoryDatabase();
      addTearDown(db.close);
      final File snapshot = await snapshotOf(db, 'migawka.db');
      final Directory media = Directory('${tmp.path}/media')..createSync();
      File('${media.path}/b.jpg').writeAsBytesSync([2]);
      File('${media.path}/a.jpg').writeAsBytesSync([1]);
      final BackupHistory history = BackupHistory(
        Directory('${tmp.path}/history'),
      );
      await history.record(snapshot, '2026-12-15');
      final File output = File('${tmp.path}/kopia.age');
      final BackupManifest manifest = await writeEncryptedBackup(
        snapshot: snapshot,
        days: history.states(),
        mediaDir: media,
        recipient: identity.recipient,
        output: output,
        createdAt: DateTime.utc(2026, 12, 15),
      );
      final List<TarEntry> entries = await openBackupFile(
        output,
        identity,
        Directory('${tmp.path}/otwarta'),
      );
      expect(entries.map((e) => e.path), [
        'friendsheet.db',
        'history/2026-12-15.db',
        'media/a.jpg',
        'media/b.jpg',
        'manifest.json',
      ]);
      expect(
        manifest.dataFingerprint,
        isNot(await fingerprintOf(db)),
        reason: 'fingerprintOf counts no photos; the backup counts two',
      );
      expect(manifest.history.single.dataFingerprint, manifest.dataFingerprint);
    },
  );
}
