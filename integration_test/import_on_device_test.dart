import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/compare.dart';
import 'package:friendsheet/import/firebase_copy.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

import '../test/support/fake_copy.dart';

// ISSUE-004 on Android: the app's own storage, its bundled SQLite and its code import the made-up copy — the first time
// the database is opened by the app on a device (ISSUE-003 closure). A folder of its own under the app's support
// directory, so the app's friendsheet.db is not touched. Run: flutter test integration_test/ -d <emulator>
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'import on the device: the same fingerprint twice, and again after reopening',
    (tester) async {
      final Directory support = await getApplicationSupportDirectory();
      final Directory dir = Directory('${support.path}/integration_test');
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      dir.createSync(recursive: true);
      final DataLocation location = DataLocation.inDirectory(dir);

      FriendsheetDatabase db = FriendsheetDatabase.atFile(
        location.databaseFile,
      );
      final ImportReport first = await importCopy(db, fakeCopy());
      expect(first.problems, isEmpty);
      expect(first.inDatabase, fakeCopyCounts);
      final DataState state = await readDataState(
        db,
        mediaDir: location.mediaDir,
      );
      expect(state.schemaVersion, 1);
      expect((await importCopy(db, fakeCopy())).imported, isTrue);
      expect(
        (await readDataState(db, mediaDir: location.mediaDir)).fingerprint,
        state.fingerprint,
      );
      await db.close();
      expect(location.databaseFile.existsSync(), isTrue);

      db = FriendsheetDatabase.atFile(location.databaseFile);
      final DataState reopened = await readDataState(
        db,
        mediaDir: location.mediaDir,
      );
      expect(reopened.fingerprint, state.fingerprint);
      expect(reopened.rowCounts['meetings'], 6);
      expect(
        await compareWithCopy(db, readFirebaseCopy(fakeCopy()).copy!),
        isEmpty,
      );
      // The Polish day does not follow the emulator's zone (UTC): the same days as on any computer.
      for (final MapEntry<int, String> e in fakeMeetingDays.entries) {
        final String day =
            (await db
                    .customSelect(
                      "SELECT day FROM meetings WHERE legacy_id = '${meetingId(e.key)}'",
                    )
                    .getSingle())
                .read<String>('day');
        expect(day, e.value);
      }
      await db.close();
      dir.deleteSync(recursive: true);
    },
  );
}
