import 'package:flutter/material.dart';

import '../activities/activity_keys.dart';
import '../activities/activity_tree.dart';
import 'bar_title.dart';
import 'choice_tile.dart';
import 'theme.dart';

// The icons of activities and groups (ISSUE-014; vault 05_DESIGN/aktywnosci.md → Icons): each key of the first version
// shows a filled, rounded Material icon from the SDK (style.md → Icons) — the meaning of the old picture of that key,
// not the picture (generated figures outside style D). 52 keys, 52 different icons. The keys and their Polish labels
// live in lib/activities/activity_keys.dart.

const Map<String, IconData> _icons = {
  otherIconKey: Icons.category_rounded,
  'coffee': Icons.local_cafe_rounded,
  'meal': Icons.restaurant_rounded,
  'cook': Icons.soup_kitchen_rounded,
  'cake': Icons.cake_rounded,
  'drink': Icons.sports_bar_rounded,
  'drink2': Icons.local_drink_rounded,
  'bootles': Icons.liquor_rounded,
  'walk': Icons.directions_walk_rounded,
  'running': Icons.directions_run_rounded,
  'bicycle': Icons.directions_bike_rounded,
  'gym': Icons.fitness_center_rounded,
  'pool': Icons.pool_rounded,
  'ski': Icons.downhill_skiing_rounded,
  'boat': Icons.rowing_rounded,
  'sport': Icons.emoji_events_rounded,
  'cinema': Icons.movie_rounded,
  'party': Icons.celebration_rounded,
  'dance': Icons.nightlife_rounded,
  'sing': Icons.mic_rounded,
  'guitar': Icons.music_note_rounded,
  'museum': Icons.museum_rounded,
  'city': Icons.location_city_rounded,
  'date': Icons.favorite_rounded,
  'suit': Icons.checkroom_rounded,
  'superhero': Icons.shield_rounded,
  'forrest': Icons.forest_rounded,
  'mountain': Icons.terrain_rounded,
  // Not `landscape`: in the rounded font it is nearly `terrain` (emulator, 2026-12-18) — two keys, two icons.
  'mountain2': Icons.hiking_rounded,
  'fire': Icons.local_fire_department_rounded,
  'fire2': Icons.fireplace_rounded,
  'plant': Icons.eco_rounded,
  'plant2': Icons.local_florist_rounded,
  'sauna': Icons.hot_tub_rounded,
  'plane': Icons.flight_rounded,
  'map': Icons.map_rounded,
  'map2': Icons.explore_rounded,
  'backpack': Icons.backpack_rounded,
  'house': Icons.home_rounded,
  'house2': Icons.cottage_rounded,
  'family': Icons.family_restroom_rounded,
  'meeting': Icons.table_restaurant_rounded,
  'rest': Icons.weekend_rounded,
  'phone': Icons.call_rounded,
  'laptop': Icons.laptop_rounded,
  'game': Icons.casino_rounded,
  'book': Icons.menu_book_rounded,
  'paint': Icons.brush_rounded,
  'camera': Icons.photo_camera_rounded,
  'ring': Icons.diamond_rounded,
  'holiday': Icons.redeem_rounded,
  'money': Icons.payments_rounded,
};

/// The icon of activity key [key]; an unknown or empty key — "inna".
IconData activityIcon(String? key) => _icons[key] ?? Icons.category_rounded;

/// The icon of a group with key [key]: a known key — its icon; none or unknown — the group icon (the first version
/// showed the group icon for a group without one).
IconData groupIcon(String? key) => _icons[key] ?? Icons.groups_rounded;

/// Every key with its icon, for a test that the map and the keys agree.
Map<String, IconData> get activityIconMap => _icons;

/// An activity's disc: its white icon on its colour (D4 = K-b — a child in its parent's colour). [id] is negative for
/// one typed on "Nowe spotkanie" and not saved yet.
class ActivityDisc extends StatelessWidget {
  const ActivityDisc({
    super.key,
    required this.id,
    this.parentId,
    required this.icon,
    this.size = 28,
  });

  final int id;
  final int? parentId;
  final String? icon;
  final double size;

  @override
  Widget build(BuildContext context) => IconDisc(
    id: id,
    color: FriendsheetPalette.activityDiscOf(id, parentId),
    icon: activityIcon(icon),
    size: size,
  );
}

/// A group's disc: its icon ([groupIcon]) on the group's colour.
class GroupDisc extends StatelessWidget {
  const GroupDisc({
    super.key,
    required this.id,
    required this.icon,
    this.size = 28,
  });

  final int id;
  final String? icon;
  final double size;

  @override
  Widget build(BuildContext context) =>
      IconDisc(id: id, icon: groupIcon(icon), size: size);
}

/// The top of a screen about one activity — its disc, its whole name and a line under it — as #G2 on a group's screen
/// ("Kto przy" and "Połącz z inną", ISSUE-035: the bar holds only the screen's own title).
class ActivityHeadline extends StatelessWidget {
  const ActivityHeadline({
    super.key,
    required this.node,
    required this.name,
    this.line,
  });

  /// Null for an activity that is not in the journal any more: the name stands without a disc.
  final ActivityNode? node;
  final String name;
  final String? line;

  @override
  Widget build(BuildContext context) {
    final ActivityNode? node = this.node;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Row(
        children: [
          if (node != null) ...[
            ExcludeSemantics(
              child: ActivityDisc(
                id: node.id,
                parentId: node.parentId,
                icon: node.icon,
                size: 56,
              ),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                screenHeadline(context, name),
                if (line != null)
                  Text(
                    line!,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: FriendsheetPalette.of(context).textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
