import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/activities/activity_keys.dart';
import 'package:friendsheet/app/activity_icons.dart';
import 'package:friendsheet/app/theme.dart';

// ISSUE-014, conditions 6 (every key of the first version has an icon; unknown → "inna"; a group without one → the
// group icon) and 7 (the palette of activities: each colour ≥ 4.5:1 with the white icon; K-b — a child in its parent's
// colour). The keys: vault 05_DESIGN/aktywnosci.md → Icons.

/// The 51 keys of the first version's `kActivityIcons` and its fallback "category" (Friendsheet-App, read-only).
const List<String> _firstVersion = [
  'backpack',
  'bicycle',
  'boat',
  'book',
  'bootles',
  'cake',
  'camera',
  'cinema',
  'city',
  'coffee',
  'cook',
  'dance', //
  'date',
  'drink',
  'drink2',
  'family',
  'fire',
  'fire2',
  'forrest',
  'game',
  'guitar',
  'gym',
  'holiday',
  'house', //
  'house2',
  'laptop',
  'map',
  'map2',
  'meal',
  'meeting',
  'money',
  'mountain',
  'mountain2',
  'museum',
  'paint',
  'party', //
  'phone',
  'plane',
  'plant',
  'plant2',
  'pool',
  'rest',
  'ring',
  'running',
  'sauna',
  'sing',
  'ski',
  'sport',
  'suit', //
  'superhero', 'walk', 'category',
];

double _contrast(Color a, Color b) {
  final double la = a.computeLuminance(), lb = b.computeLuminance();
  return (la > lb ? la + 0.05 : lb + 0.05) / (la > lb ? lb + 0.05 : la + 0.05);
}

void main() {
  test(
    '52 keys: the first version\'s 51 and "category", each with a different icon and a Polish label',
    () {
      final List<String> keys = [
        for (final IconKeyGroup g in iconKeyGroups)
          for (final IconKey k in g.keys) k.key,
      ];
      expect(keys.length, 52);
      expect(keys.toSet(), _firstVersion.toSet());
      expect(
        activityIconMap.keys.toSet(),
        keys.toSet(),
        reason: 'the map and the keys agree',
      );
      expect(
        activityIconMap.values.map((i) => i.codePoint).toSet().length,
        52,
        reason:
            'two keys, two icons — also drink/drink2, fire/fire2, house/house2, map/map2, mountain/mountain2, plant/plant2',
      );
      for (final String k in keys) {
        expect(iconKeyLabel(k).trim(), isNotEmpty, reason: k);
        expect(isKnownIconKey(k), isTrue);
      }
      // Every icon is a rounded one (style.md → Icons): its font is Material Icons, never the outlined family.
      for (final IconData i in activityIconMap.values) {
        expect(i.fontFamily, 'MaterialIcons');
      }
      expect(
        iconKeyGroups.first.keys.single.key,
        otherIconKey,
        reason: '"inna" first in the grid',
      );
    },
  );

  test(
    'unknown or empty → "inna"; a group: none or unknown → the group icon, a key → its icon',
    () {
      for (final String? k in [null, '', 'star', 'park', 'group_work']) {
        expect(activityIcon(k), Icons.category_rounded, reason: '$k');
        expect(groupIcon(k), Icons.groups_rounded, reason: '$k');
        expect(isKnownIconKey(k), isFalse);
        expect(iconKeyLabel(k), 'inna');
      }
      expect(activityIcon('coffee'), Icons.local_cafe_rounded);
      expect(groupIcon('party'), Icons.celebration_rounded);
      expect(activityIcon('mountain2'), isNot(activityIcon('mountain')));
    },
  );

  test(
    'the palette: twelve colours, each ≥ 4.5:1 with the white icon; the eight of people stay',
    () {
      expect(FriendsheetPalette.activityDiscs.length, 12);
      expect(FriendsheetPalette.activityDiscs.toSet().length, 12);
      for (final Color c in FriendsheetPalette.activityDiscs) {
        expect(
          _contrast(c, Colors.white),
          greaterThanOrEqualTo(4.5),
          reason: '$c',
        );
      }
      expect(
        FriendsheetPalette.activityDiscs,
        isNot(contains(const Color(0xFFB85A0B))),
      );
      expect(
        FriendsheetPalette.discs.length,
        8,
        reason: 'people and groups unchanged',
      );
    },
  );

  test(
    'K-b: a child in its parent\'s colour, the first level by its own id, a typed one too',
    () {
      for (int parent = 1; parent < 30; parent++) {
        expect(
          FriendsheetPalette.activityDiscOf(100 + parent, parent),
          FriendsheetPalette.activityDiscOf(parent, null),
        );
      }
      expect(
        {
          for (int id = 1; id <= 12; id++)
            FriendsheetPalette.activityDiscOf(id, null),
        }.length,
        12,
        reason: 'twelve tops, twelve colours',
      );
      expect(
        FriendsheetPalette.activityDiscOf(-3, null),
        FriendsheetPalette.activityDiscOf(3, null),
      );
    },
  );
}
