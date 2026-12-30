import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/import/compare.dart';
import 'package:friendsheet/import/firebase_copy.dart';
import 'package:friendsheet/import/importer.dart';

import '../../tool/review_copy.dart';
import '../support/database_helpers.dart';

// ISSUE-019: the made-up journal of several years (tool/review_copy.dart) — imported without a difference, the same on
// every call, and nobody in it has a surname outside the made-up stems (friendsheet-agents personal-data.md).
void main() {
  test('imported without a difference; the same on every call', () async {
    final db = memoryDatabase();
    addTearDown(db.close);
    final ImportReport report = await importCopy(db, reviewFakeCopy());
    expect(report.problems, isEmpty);
    expect(
      await compareWithCopy(db, readFirebaseCopy(reviewFakeCopy()).copy!),
      isEmpty,
    );
    expect(jsonEncode(reviewFakeCopy()), jsonEncode(reviewFakeCopy()));
  });

  test(
    'surnames only from the made-up stems, everybody with another first name',
    () {
      for (final (String first, String last) in reviewPeople) {
        expect(
          ['Wymyśl', 'Testow', 'Zmyśl', 'Przykład'].any(last.startsWith),
          isTrue,
          reason: '$first $last',
        );
      }
      expect({
        for (final p in reviewPeople) p.$1,
      }, hasLength(reviewPeople.length));
    },
  );

  test(
    'made for a day: a birthday on it, nothing after it but the planned one',
    () {
      final FirebaseCopy copy = readFirebaseCopy(
        reviewFakeCopy(today: DateTime(2027, 1, 9)),
      ).copy!;
      expect(
        copy.persons.where((p) => p.birthDayMonth == '01-09'),
        hasLength(1),
      );
      expect(
        copy.meetings
            .where((m) => m.date.isAfter(DateTime.utc(2027, 1, 10)))
            .map((m) => m.name),
        ['Kulig'],
      );
    },
  );
}
