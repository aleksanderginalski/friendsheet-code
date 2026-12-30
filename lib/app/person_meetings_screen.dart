import 'package:flutter/material.dart';

import '../data/database.dart';
import '../meetings/meeting_list.dart';
import '../meetings/meeting_rules.dart';
import 'bar_title.dart';
import 'meeting_list_view.dart';
import 'meeting_screen.dart';

/// A person's meetings, opened from their screen (osoba.md #R4, ISSUE-012): the list of meetings of the start screen
/// (lista-spotkan.md) with the person's filter from the start and without the start's header. "Back" clears the typed
/// text, then goes back to the person.
class PersonMeetingsScreen extends StatefulWidget {
  const PersonMeetingsScreen({
    super.key,
    required this.database,
    required this.personId,
    required this.meetingScreen,
    this.clock = DateTime.now,
  });

  final FriendsheetDatabase database;
  final int personId;
  final Widget Function(int meetingId) meetingScreen;
  final DateTime Function() clock;

  @override
  State<PersonMeetingsScreen> createState() => _PersonMeetingsScreenState();
}

class _PersonMeetingsScreenState extends State<PersonMeetingsScreen> {
  late Future<MeetingListData> _data = _read();
  MeetingListData? _known;

  Future<MeetingListData> _read() async {
    final MeetingListData d = await readMeetingList(
      widget.database,
      today: calendarDay(widget.clock()),
    );
    _known = d;
    return d;
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _data = _read();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const BarTitle('Spotkania')),
    body: SafeArea(
      top: false,
      child: FutureBuilder<MeetingListData>(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.hasError && _known == null) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Nie udało się odczytać spotkań.',
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            );
          }
          return MeetingList(
            database: widget.database,
            data: snapshot.data ?? _known,
            header: const [],
            initialPersonId: widget.personId,
            onChanged: _reload,
            today: calendarDay(widget.clock()),
            clock: widget.clock,
            openMeeting: (id) =>
                Navigator.of(context).push<MeetingScreenResult>(
                  MaterialPageRoute(builder: (_) => widget.meetingScreen(id)),
                ),
          );
        },
      ),
    ),
  );
}
