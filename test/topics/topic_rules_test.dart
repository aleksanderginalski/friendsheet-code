import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/topics/topic_rules.dart';

// ISSUE-015 (vault backlog/issues/ISSUE-015-topics.md → AC → evidence, condition 2): the rules of a topic — the key that
// finds a pair's copy (the first version's rule) and "kiedy wrócić" in the first version's format, shown in Polish (T-c),
// with the nearest year (T-f).

const String nb = '\u00a0';

void main() {
  test(
    'the key of a copy: trimmed, lower case; Polish letters not folded (the first version)',
    () {
      expect(topicKey('  Wymyślony Temat '), 'wymyślony temat');
      expect(topicKey('WYMYŚLONY'), topicKey('wymyślony'));
      expect(topicKey('wymyslony'), isNot(topicKey('wymyślony')));
    },
  );

  test(
    'every month of the old format in Polish, in the locative; one outside the format stays as stored',
    () {
      const List<String> english = [
        'January',
        'February',
        'March',
        'April',
        'May',
        'June',
        'July',
        'August',
        'September',
        'October',
        'November',
        'December',
      ];
      const List<String> polish = [
        'w${nb}styczniu',
        'w${nb}lutym',
        'w${nb}marcu',
        'w${nb}kwietniu',
        'w${nb}maju',
        'w${nb}czerwcu',
        'w${nb}lipcu',
        'w${nb}sierpniu',
        'we wrześniu',
        'w${nb}październiku',
        'w${nb}listopadzie',
        'w${nb}grudniu',
      ];
      for (int m = 1; m <= 12; m++) {
        final String label = '${english[m - 1]} 2027';
        expect(parseWhen(label), (month: m, year: 2027));
        expect(whenLabel((month: m, year: 2027)), label);
        expect(whenPolish(label), '${polish[m - 1]} 2027');
      }
      for (final String other in [
        'Testowy kontekst 9',
        'july 2026',
        'Juli 2026',
        'July 26',
        ' July 2026',
        'July 2026 ',
      ]) {
        expect(parseWhen(other), isNull, reason: other);
        expect(whenPolish(other), other);
      }
      expect(whenPolish(null), isNull);
      expect(() => whenLabel((month: 13, year: 2027)), throwsRangeError);
    },
  );

  test(
    'a month without a year takes the nearest year in which it has not passed (T-f)',
    () {
      final DateTime december = DateTime(2026, 12, 18);
      expect(nearestYear(12, december), 2026);
      expect(nearestYear(7, december), 2027);
      expect(nearestYear(1, december), 2027);
      final DateTime march = DateTime(2027, 3, 1);
      expect(nearestYear(3, march), 2027);
      expect(nearestYear(2, march), 2028);
    },
  );
}
