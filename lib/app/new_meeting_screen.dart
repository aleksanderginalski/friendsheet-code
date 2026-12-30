import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../activities/activity_writer.dart' show activityNameMatch;
import '../data/database.dart';
import '../meetings/meeting_details.dart';
import '../meetings/meeting_rules.dart';
import '../meetings/meeting_writer.dart';
import '../meetings/search.dart';
import '../meetings/suggestions.dart';
import '../photos/photo_preparer.dart';
import '../topics/topic_list.dart';
import '../topics/topic_writer.dart';
import 'activity_icons.dart';
import 'choice_tile.dart';
import 'lip_button.dart';
import 'new_person_sheet.dart';
import 'photo_section.dart';
import 'polish.dart';
import 'suggestion_row.dart';
import 'theme.dart';
import 'topic_question.dart';
import 'utf16_limit.dart';
import 'warning_box.dart';

/// "Nowe spotkanie" (ISSUE-009; vault 05_DESIGN/nowe-spotkanie.md — the element numbers in comments are its #).
///
/// The author types people and activities with a finger (D-014), so the field is the main way and stays active after a
/// choice; recently seen people, pairs and groups are a shortcut under the active, empty field (stop #1: W2). A group
/// opens into its people, and the author taps who was there or "Wszyscy" (stop #1: G3). One transaction writes the
/// meeting together with any person or activity typed here (meeting_writer.dart). Returns true to the start screen when
/// a meeting was saved.
///
/// With [editing] it is "Popraw spotkanie" (ISSUE-010; nowe-spotkanie.md → Edit mode, E1–E11): the same screen filled
/// with a stored meeting, without the note (ISSUE-011) and without the "Zapisane!" panel; "Zapisz zmiany" works once
/// something changed, and writes only that ([updateMeeting]). Returns true when changes were saved.
class NewMeetingScreen extends StatefulWidget {
  const NewMeetingScreen({
    super.key,
    required this.database,
    this.clock = DateTime.now,
    this.suggestions,
    this.savedPanelFor = const Duration(seconds: 4),
    this.editing,
    this.photos,
  });

  final FriendsheetDatabase database;

  /// "Zdjęcia · można później" (#11a, ISSUE-017 D4 = N-a); without it — and in the edit mode — the screen has no
  /// such row.
  final PhotoServices? photos;

  /// The meeting to correct; null — a new meeting.
  final MeetingDetails? editing;
  final DateTime Function() clock;

  /// Where the suggestions come from; by default [readSuggestions] on [database] (tests may give their own).
  final Future<SuggestionData> Function()? suggestions;

  /// How long "Zapisane!" stays before the screen closes by itself (#13).
  final Duration savedPanelFor;

  @override
  State<NewMeetingScreen> createState() => _NewMeetingScreenState();
}

enum _Day { today, yesterday, other }

class _NewMeetingScreenState extends State<NewMeetingScreen> {
  SuggestionData _data = SuggestionData.empty;

  /// Chosen people and activities, in the order chosen. A negative id = typed here, not in the journal yet.
  final List<PersonOption> _people = [];
  final Map<int, NewPerson> _newPeople = {};
  final List<ActivityOption> _activities = [];
  int _nextNewId = -1;

  _Day _day = _Day.today;
  DateTime? _otherDay;
  int _weight = meetingDefaultWeight;
  bool _more = false;
  GroupOption? _openGroup;

  bool _nameVisited = false;
  bool _nameError = false;
  bool _saving = false;
  String? _saveError;
  bool _saved = false;
  String _savedSummary = '';

  /// #11a (ISSUE-017): the photos picked here, prepared and waiting outside the media directory until the save moves
  /// them in; how many are still being prepared, and what went wrong.
  final List<_PickedPhoto> _photos = [];
  int _preparing = 0;
  int _prepared = 0;
  String? _photoProblem;

  /// #13a (ISSUE-015): the open topics of the saved meeting's people; null — the panel #13 as before.
  List<QuestionGroup>? _question;
  bool _leaving = false;
  Timer? _leaveTimer;

  final TextEditingController _who = TextEditingController();
  final TextEditingController _what = TextEditingController();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _note = TextEditingController();
  final FocusNode _whoFocus = FocusNode(debugLabel: 'kto');
  final FocusNode _whatFocus = FocusNode(debugLabel: 'co');
  final FocusNode _nameFocus = FocusNode(debugLabel: 'nazwa');
  final FocusNode _noteFocus = FocusNode(debugLabel: 'notatka');

  /// Focus is somewhere in the "Kto" or "Co robiliście?" area (the field or a suggestion): the shortcuts show and the
  /// save bar hides, so the suggestions have room above the keyboard (#12b).
  bool _whoArea = false;
  bool _whatArea = false;
  final GlobalKey _whoHeader = GlobalKey();
  final GlobalKey _whatHeader = GlobalKey();
  final GlobalKey _whoField = GlobalKey();
  final GlobalKey _whatField = GlobalKey();

  @override
  void initState() {
    super.initState();
    final MeetingDetails? stored = widget.editing;
    if (stored != null) {
      // E2–E7: the stored meeting, the activities as shown (a parent stored with its child comes back with it).
      _people.addAll(stored.people);
      _activities.addAll([
        for (final StoredActivity activity in stored.shownActivities)
          ActivityOption(
            id: activity.id,
            name: activity.name,
            parentId: activity.parentId,
            parentName: activity.parentName,
            icon: activity.icon,
          ),
      ]);
      _weight = stored.weight;
      _name.text = stored.name;
      final List<int> d = stored.day.split('-').map(int.parse).toList();
      final DateTime day = DateTime(d[0], d[1], d[2]);
      if (day == _today) {
        _day = _Day.today;
      } else if (day == DateTime(_today.year, _today.month, _today.day - 1)) {
        _day = _Day.yesterday;
      } else {
        _day = _Day.other;
        _otherDay = day;
      }
    }
    _nameFocus.addListener(_nameFocusChanged);
    final Future<SuggestionData> Function() load =
        widget.suggestions ??
        () => readSuggestions(
          widget.database,
          today: calendarDay(widget.clock()),
        );
    unawaited(
      load().then((data) {
        if (mounted) setState(() => _data = data);
      }),
    );
  }

  @override
  void dispose() {
    _leaveTimer?.cancel();
    // Photos picked but not saved: their prepared copies go (moved ones belong to a row, or to the sweep).
    if (!_saved) {
      for (final _PickedPhoto photo in _photos) {
        if (photo.placed == null) unawaited(_deleteStaged(photo.staged));
      }
    }
    for (final TextEditingController c in [_who, _what, _name, _note]) {
      c.dispose();
    }
    for (final FocusNode f in [_whoFocus, _whatFocus, _nameFocus, _noteFocus]) {
      f.dispose();
    }
    super.dispose();
  }

  // ---------------------------------------------------------------------------------------------------- state helpers

  DateTime get _today {
    final DateTime now = widget.clock();
    return DateTime(now.year, now.month, now.day);
  }

  DateTime get _chosenDay => switch (_day) {
    _Day.today => _today,
    _Day.yesterday => DateTime(_today.year, _today.month, _today.day - 1),
    _Day.other => _otherDay ?? _today,
  };

  List<PersonOption> get _everyone => [
    ..._data.people,
    ..._people.where((p) => p.isNew),
  ];

  Set<int> get _chosenPeople => {for (final p in _people) p.id};
  Set<int> get _chosenActivities => {
    for (final ActivityOption activity in _activities) activity.id,
  };

  bool get _isEdit => widget.editing != null;

  /// In the edit mode people and activities are missing only when the meeting had them (E-b).
  List<String> get _missing {
    final MeetingDetails? stored = widget.editing;
    return [
      if (_people.isEmpty && (stored == null || stored.people.isNotEmpty))
        'kto',
      if (_activities.isEmpty &&
          (stored == null || stored.shownActivities.isNotEmpty))
        'co',
      if (_name.text.trim().isEmpty) 'nazwa',
    ];
  }

  /// The edit mode: something differs from the stored meeting (E8, E-c).
  bool get _changed {
    final MeetingDetails? stored = widget.editing;
    if (stored == null) return true;
    // Untrimmed: a stored name with spaces at its ends is not a change (meeting_writer.dart → updateMeeting).
    return _name.text != stored.name ||
        calendarDay(_chosenDay) != stored.day ||
        _weight != stored.weight ||
        !_sameIds(
          [for (final p in _people) p.id],
          [for (final p in stored.people) p.id],
        ) ||
        !_sameIds(
          [for (final activity in _activities) activity.id],
          [for (final activity in stored.shownActivities) activity.id],
        );
  }

  static bool _sameIds(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  bool get _dirty => _isEdit
      ? _changed
      : _people.isNotEmpty ||
            _activities.isNotEmpty ||
            _name.text.isNotEmpty ||
            _note.text.isNotEmpty ||
            _photos.isNotEmpty ||
            _preparing > 0 ||
            _day != _Day.today ||
            _weight != meetingDefaultWeight;

  void _nameFocusChanged() {
    if (_nameFocus.hasFocus) {
      _nameVisited = true;
    } else if (_nameVisited && _name.text.trim().isEmpty) {
      setState(() => _nameError = true);
    }
  }

  /// While typing: when many chosen tiles pushed the field down (a whole group of 25), the suggestions under it would
  /// sit behind the keyboard — bring the field to the top. Not when it is near the top already (the typical entry keeps
  /// its header in view).
  void _keepNearTop(GlobalKey field) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final BuildContext? c = field.currentContext;
      if (c == null || !mounted) return;
      final RenderObject? box = c.findRenderObject();
      final RenderObject? viewport = Scrollable.maybeOf(
        c,
      )?.context.findRenderObject();
      if (box is! RenderBox || viewport is! RenderBox) return;
      final double top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      if (top <= viewport.size.height * 0.3) return;
      unawaited(
        Scrollable.ensureVisible(
          c,
          alignment: 0,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 200),
        ),
      );
    });
  }

  /// The header of the area at the top of the screen, so the suggestions have room above the keyboard (#5).
  void _scrollToTop(GlobalKey header) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final BuildContext? c = header.currentContext;
      if (c == null || !mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          c,
          alignment: 0,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 200),
        ),
      );
    });
  }

  void _addPeople(Iterable<int> ids) {
    setState(() {
      for (final int id in ids) {
        if (_chosenPeople.contains(id)) continue;
        final PersonOption? p = _personById(id);
        if (p != null) _people.add(p);
      }
      _who.clear();
      final GroupOption? g = _openGroup;
      if (g != null && g.memberIds.every(_chosenPeople.contains)) {
        _openGroup = null;
      }
    });
    _whoFocus.requestFocus();
  }

  PersonOption? _personById(int id) {
    for (final PersonOption p in _everyone) {
      if (p.id == id) return p;
    }
    return null;
  }

  void _addActivity(ActivityOption a) {
    setState(() {
      if (!_chosenActivities.contains(a.id)) _activities.add(a);
      _what.clear();
    });
    _whatFocus.requestFocus();
  }

  void _whoAction() {
    if (_who.text.trim().isEmpty) {
      _whatFocus.requestFocus();
      return;
    }
    final List<PersonMatch> found = searchPersons(
      _data.people,
      _who.text,
      _chosenPeople,
    );
    if (found.isNotEmpty) _addPeople([found.first.person.id]);
  }

  void _whatAction() {
    if (_what.text.trim().isEmpty) {
      _nameFocus.requestFocus();
      return;
    }
    final List<ActivityOption> found = searchActivities(
      _data.activities,
      _what.text,
      _chosenActivities,
    );
    if (found.isNotEmpty) _addActivity(found.first);
  }

  Future<void> _pickDay() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _day == _Day.other ? (_otherDay ?? _today) : _today,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
      helpText: 'Dzień spotkania',
    );
    if (picked == null || !mounted) return;
    setState(() {
      final DateTime d = DateTime(picked.year, picked.month, picked.day);
      if (d == _today) {
        _day = _Day.today;
      } else if (d == DateTime(_today.year, _today.month, _today.day - 1)) {
        _day = _Day.yesterday;
      } else {
        _day = _Day.other;
        _otherDay = d;
      }
    });
  }

  Future<void> _newPerson() async {
    final List<String> words = _who.text.trim().split(RegExp(r'\s+'));
    final NewPersonResult? result = await showModalBottomSheet<NewPersonResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => NewPersonSheet(
        firstName: _capitalised(words.first),
        lastName: words.skip(1).map(_capitalised).join(' '),
        everyone: _everyone,
      ),
    );
    if (!mounted) return;
    switch (result) {
      // CreatedPerson comes only with the sheet's own write, which this screen does not give.
      case null || CreatedPerson():
        break;
      case PickExisting(:final int id):
        _addPeople([id]);
        return;
      case CreateNew(:final NewPerson person):
        final int id = _nextNewId--;
        setState(() {
          _newPeople[id] = person;
          _people.add(
            PersonOption(
              id: id,
              firstName: person.firstName.trim(),
              lastName: person.lastName?.trim(),
              nicknames: [
                if ((person.nickname ?? '').trim().isNotEmpty)
                  person.nickname!.trim(),
              ],
            ),
          );
          _who.clear();
        });
    }
    _whoFocus.requestFocus();
  }

  void _newActivity() {
    final String name = _capitalised(_what.text.trim());
    _addActivity(ActivityOption(id: _nextNewId--, name: name));
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _saveError = null;
    });
    final MeetingDetails? stored = widget.editing;
    if (stored != null) {
      await _saveChanges(stored);
      return;
    }
    // #11a: the photos move into the media directory before the meeting's transaction (ADR-005); a failed save keeps
    // them placed for the next try, and a meeting never saved leaves them to the sweep.
    final List<String> photoPaths = [];
    final PhotoServices? services = widget.photos;
    if (services != null) {
      try {
        for (final _PickedPhoto photo in _photos) {
          photo.placed ??= await services.store.place(photo.staged);
          photoPaths.add(photo.placed!);
        }
      } on Object {
        if (mounted) {
          setState(() {
            _saving = false;
            _saveError = 'nie zapisano spotkania. Spróbuj jeszcze raz.';
          });
        }
        return;
      }
    }
    final MeetingDraft draft = MeetingDraft(
      day: calendarDay(_chosenDay),
      name: _name.text,
      weight: _weight,
      note: _note.text,
      photos: photoPaths,
      people: [
        for (final p in _people)
          p.isNew ? _newPeople[p.id]! : ExistingPerson(p.id),
      ],
      activities: [
        for (final ActivityOption activity in _activities)
          activity.isNew
              ? NewActivity(activity.name)
              : ExistingActivity(activity.id),
      ],
    );
    try {
      await saveNewMeeting(widget.database, draft, now: widget.clock());
    } on MeetingDraftRejected catch (e) {
      // The problems name no person and quote no text (meeting_writer.dart) — safe to show.
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError = 'nie zapisano spotkania (${e.problems.first}).';
        });
      }
      return;
    } on Object {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError = 'nie zapisano spotkania. Spróbuj jeszcze raz.';
        });
      }
      return;
    }
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    // #13a: the meeting is saved; now the question, when its people have open topics. A failed read only skips it.
    List<QuestionGroup> question = const [];
    try {
      question = await readTopicQuestion(
        widget.database,
        [
          for (final p in _people)
            if (!p.isNew) p.id,
        ],
        calendarDay(_chosenDay),
        widget.clock(),
      );
    } on Object {
      question = const [];
    }
    if (!mounted) return;
    final int n = _people.length, a = _activities.length;
    final int fresh = _people.where((p) => p.isNew).length;
    setState(() {
      _saving = false;
      _saved = true;
      _savedSummary = [
        '$n ${plural(n, 'osoba', 'osoby', 'osób')}',
        '$a ${plural(a, 'aktywność', 'aktywności', 'aktywności')}',
        if (photoPaths.isNotEmpty)
          '${photoPaths.length} ${plural(photoPaths.length, 'zdjęcie', 'zdjęcia', 'zdjęć')}',
        _dayWords(),
        if (fresh > 0)
          '$fresh ${plural(fresh, 'nowa osoba', 'nowe osoby', 'nowych osób')}',
      ].join(' · ');
      _question = question.isEmpty ? null : question;
    });
    // The question waits for an answer; only the plain panel closes by itself.
    if (question.isEmpty) _leaveTimer = Timer(widget.savedPanelFor, _leave);
  }

  /// "Odhacz omówione" (#13a): the ticked topics — with their copies with the partners — discussed, then the start
  /// screen with "Cofnij".
  Future<void> _tick(List<QuestionTopic> ticked) async {
    final ArchivedTopics archived = await archiveTopics(widget.database, [
      for (final t in ticked) ...t.ids,
    ], now: widget.clock());
    if (!mounted || _leaving) return;
    _leaving = true;
    Navigator.of(context).pop(TopicsDiscussed(archived, ticked.length));
  }

  Widget _topicQuestion(List<QuestionGroup> groups) {
    final List<PersonOption> everyone = _everyone;
    return Positioned.fill(
      child: TopicQuestion(
        groups: groups,
        people: {
          for (final PersonOption person in _people)
            person.id: (
              label: shortName(person, everyone),
              fullName: person.fullName,
              firstName: person.firstName,
            ),
        },
        summary: _savedSummary,
        onLeave: _leave,
        onTick: _tick,
      ),
    );
  }

  /// E10: the changes, then back to the meeting's screen — no "Zapisane!" panel (spotkanie.md P-c).
  Future<void> _saveChanges(MeetingDetails stored) async {
    try {
      await updateMeeting(
        widget.database,
        stored.id,
        MeetingEdit(
          day: calendarDay(_chosenDay),
          name: _name.text,
          weight: _weight,
          people: [
            for (final p in _people)
              p.isNew ? _newPeople[p.id]! : ExistingPerson(p.id),
          ],
          activities: [
            for (final ActivityOption activity in _activities)
              activity.isNew
                  ? NewActivity(activity.name)
                  : ExistingActivity(activity.id),
          ],
        ),
        now: widget.clock(),
      );
    } on MeetingDraftRejected catch (e) {
      // The problems name no person and quote no text (meeting_writer.dart) — safe to show.
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError = 'nie zapisano zmian (${e.problems.first}).';
        });
      }
      return;
    } on Object {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError = 'nie zapisano zmian. Spróbuj jeszcze raz.';
        });
      }
      return;
    }
    if (!mounted) return;
    _leaving = true;
    Navigator.of(context).pop(true);
  }

  String _dayWords() => switch (_day) {
    _Day.today => 'dziś',
    _Day.yesterday => 'wczoraj',
    _Day.other => calendarDay(_chosenDay),
  };

  void _leave() {
    if (_leaving || !mounted) return;
    _leaving = true;
    _leaveTimer?.cancel();
    Navigator.of(context).pop(true);
  }

  Future<void> _confirmDiscard() async {
    final bool? drop = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        // E11 in the edit mode.
        title: Text(_isEdit ? 'Odrzucić zmiany?' : 'Odrzucić spotkanie?'),
        content: Text(
          _isEdit
              ? 'Zmiany nie zostaną zapisane.'
              : 'To, co wpisane, nie zostanie zapisane.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(_isEdit ? 'Poprawiaj dalej' : 'Wpisuj dalej'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Odrzuć'),
          ),
        ],
      ),
    );
    if (drop == true && mounted) {
      _leaving = true;
      Navigator.of(context).pop(false);
    }
  }

  // ------------------------------------------------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final bool typingChoices = _whoArea || _whatArea;
    return PopScope<Object?>(
      canPop: !_dirty || _saved || _leaving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_confirmDiscard());
      },
      child: Scaffold(
        body: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: _isEdit ? 'Popraw spotkanie' : 'Nowe spotkanie',
          child: Stack(
            children: [
              SafeArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _topBar(p),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!_isEdit) _title(context),
                            _header(context, 'Kiedy'),
                            _days(),
                            _whoSection(context, p),
                            _whatSection(context, p),
                            _header(context, 'Nazwa'),
                            _nameField(),
                            // E6: notes are corrected on the meeting's screen (ISSUE-011).
                            if (!_isEdit) ...[
                              _header(
                                context,
                                'Notatka',
                                aside: 'można później',
                              ),
                              _noteField(),
                              if (widget.photos != null) ...[
                                _header(
                                  context,
                                  'Zdjęcia',
                                  aside: 'można później',
                                ),
                                _photoRow(context, p),
                              ],
                            ],
                            _moreSection(context, p),
                            // Room to bring a header to the top while choosing, even near the end of the screen.
                            if (typingChoices)
                              SizedBox(
                                height: MediaQuery.sizeOf(context).height * 0.6,
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (!typingChoices) _saveBar(context, p),
                  ],
                ),
              ),
              // Outside the bottom SafeArea: the green reaches the screen edge under the gesture bar (ui review).
              if (_question case final List<QuestionGroup> q)
                _topicQuestion(q)
              else
                _savedPanel(context, p),
            ],
          ),
        ),
      ),
    );
  }

  /// #1: ✕ and the progress bar "kto · co · nazwa" (decoration — #12a carries the words). E1 in the edit mode: ✕ and
  /// the title "Popraw spotkanie".
  Widget _topBar(FriendsheetPalette p) {
    if (_isEdit) {
      return Padding(
        padding: const EdgeInsets.only(right: 16),
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.close_rounded),
              tooltip: 'Zamknij',
              onPressed: () => unawaited(Navigator.of(context).maybePop()),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  'Popraw spotkanie',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ),
          ],
        ),
      );
    }
    final double done = (3 - _missing.length) / 3;
    final bool still = MediaQuery.disableAnimationsOf(context);
    return Padding(
      padding: const EdgeInsets.only(right: 16),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.close_rounded),
            tooltip: 'Zamknij',
            onPressed: () => unawaited(Navigator.of(context).maybePop()),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: ExcludeSemantics(
              child: Container(
                height: 14,
                decoration: BoxDecoration(
                  color: p.off,
                  borderRadius: BorderRadius.circular(99),
                ),
                alignment: Alignment.centerLeft,
                child: AnimatedFractionallySizedBox(
                  duration: still
                      ? Duration.zero
                      : const Duration(milliseconds: 250),
                  widthFactor: done,
                  child: Container(
                    decoration: BoxDecoration(
                      color: p.primary,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// #2: the question follows the day.
  Widget _title(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Semantics(
      header: true,
      child: Text(switch (_day) {
        _Day.today => 'Kto dziś był?',
        _Day.yesterday => 'Kto wczoraj był?',
        _Day.other => 'Kto był?',
      }, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontSize: 22)),
    ),
  );

  Widget _header(BuildContext context, String text, {String? aside, Key? key}) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      key: key,
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Semantics(
        header: true,
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(text: text),
              if (aside != null)
                TextSpan(
                  text: ' · $aside',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          style: theme.textTheme.titleMedium,
        ),
      ),
    );
  }

  Widget _sub(BuildContext context, String text, {Widget? action}) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          ?action,
        ],
      ),
    );
  }

  /// #3: "Dziś" · "Wczoraj" · "Inny dzień…".
  Widget _days() {
    final bool other = _day == _Day.other;
    final String otherLabel = other ? calendarDay(_chosenDay) : 'Inny dzień…';
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        ChoiceTile(
          label: 'Dziś',
          selected: _day == _Day.today,
          onTap: () => setState(() => _day = _Day.today),
        ),
        ChoiceTile(
          label: 'Wczoraj',
          selected: _day == _Day.yesterday,
          onTap: () => setState(() => _day = _Day.yesterday),
        ),
        ChoiceTile(
          label: otherLabel,
          semanticsLabel: other ? 'Inny dzień, $otherLabel' : 'Inny dzień',
          selected: other,
          onTap: () => unawaited(_pickDay()),
        ),
      ],
    );
  }

  /// #4–#6c.
  Widget _whoSection(BuildContext context, FriendsheetPalette p) {
    final List<PersonOption> everyone = _everyone;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      // Only to know whether focus is inside the area; without it the header and the field would merge into one node.
      includeSemantics: false,
      onFocusChange: (inside) {
        setState(() => _whoArea = inside);
        if (inside) _scrollToTop(_whoHeader);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(context, 'Kto', key: _whoHeader),
          if (_people.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final PersonOption person in _people)
                  ChoiceTile(
                    selected: true,
                    leading: InitialDisc(id: person.id, text: person.firstName),
                    label: shortName(person, everyone),
                    trailing: person.isNew ? _newMark(p.onSelected) : null,
                    semanticsLabel: person.isNew
                        ? '${person.fullName}, nowa osoba'
                        : person.fullName,
                    tapHint: 'usunąć',
                    onTap: () => setState(() => _people.remove(person)),
                  ),
              ],
            ),
          TextField(
            key: _whoField,
            controller: _who,
            focusNode: _whoFocus,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              hintText: 'Wpisz imię albo ksywkę',
              // At 200 % text the hint wraps instead of being cut.
              hintMaxLines: 2,
              maintainHintSize: false,
              prefixIcon: Icon(Icons.search_rounded),
            ),
            onChanged: (text) {
              setState(() => _openGroup = null);
              if (text.isNotEmpty) _keepNearTop(_whoField);
            },
            onEditingComplete: _whoAction,
          ),
          TextFieldTapRegion(child: _belowWho(context, p, everyone)),
        ],
      ),
    );
  }

  Widget _belowWho(
    BuildContext context,
    FriendsheetPalette p,
    List<PersonOption> everyone,
  ) {
    final Set<int> chosen = _chosenPeople;
    final GroupOption? group = _openGroup;
    if (group != null) {
      final List<int> rest = group.memberIds
          .where((id) => !chosen.contains(id))
          .toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sub(
            context,
            '${group.name} — kto był?',
            action: IconButton(
              icon: const Icon(Icons.close_rounded, size: 20),
              tooltip: 'Zwiń',
              onPressed: () {
                setState(() => _openGroup = null);
                _whoFocus.requestFocus();
              },
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ChoiceTile(
                label: 'Wszyscy (${rest.length})',
                accent: true,
                onTap: () => _addPeople(rest),
              ),
              for (final int id in rest)
                if (_personById(id) case final PersonOption person)
                  ChoiceTile(
                    leading: InitialDisc(id: person.id, text: person.firstName),
                    label: shortName(person, everyone),
                    semanticsLabel: person.fullName,
                    onTap: () => _addPeople([id]),
                  ),
            ],
          ),
        ],
      );
    }
    final String q = _who.text;
    if (q.trim().isNotEmpty) {
      final List<Widget> rows = [];
      final Set<int> pairsShown = {};
      for (final PersonMatch m in searchPersons(_data.people, q, chosen)) {
        final PersonOption person = m.person;
        final String? aside = m.viaNickname != null
            ? 'ksywka: ${m.viaNickname}'
            : hasNameTwin(person, everyone)
            ? personHint(person)
            : null;
        rows.add(
          SuggestionRow(
            leading: InitialDisc(id: person.id, text: person.firstName),
            title: person.fullName,
            subtitle: aside,
            onTap: () => _addPeople([person.id]),
          ),
        );
        for (final PairOption pair in _data.pairs) {
          if (!pair.personIds.contains(person.id) ||
              pairsShown.contains(pair.id)) {
            continue;
          }
          if (pair.personIds.every(chosen.contains)) continue;
          final PersonOption? other = _personById(
            pair.personAId == person.id ? pair.personBId : pair.personAId,
          );
          if (other == null) continue;
          pairsShown.add(pair.id);
          rows.add(
            SuggestionRow(
              leading: OverlappingDiscs(
                ring: p.background,
                discs: [
                  InitialDisc(id: person.id, text: person.firstName),
                  InitialDisc(id: other.id, text: other.firstName),
                ],
              ),
              title:
                  '${shortName(person, everyone)} i ${shortName(other, everyone)}',
              subtitle: 'para',
              semanticsLabel: 'Para: ${person.fullName} i ${other.fullName}',
              onTap: () => _addPeople([person.id, other.id]),
            ),
          );
        }
      }
      for (final GroupOption g in searchGroups(_data.groups, q, chosen)) {
        rows.add(
          SuggestionRow(
            leading: GroupDisc(id: g.id, icon: g.icon),
            title: g.name,
            subtitle:
                'grupa · ${g.memberIds.length} ${plural(g.memberIds.length, 'osoba', 'osoby', 'osób')}',
            semanticsLabel:
                'Grupa ${g.name}, ${g.memberIds.length} ${plural(g.memberIds.length, 'osoba', 'osoby', 'osób')}, pokaż osoby',
            onTap: () => _openGroupOf(g),
          ),
        );
      }
      rows.add(
        SuggestionRow(
          leading: Icon(Icons.person_add_rounded, color: p.primary),
          title: 'Dodaj „${q.trim()}” jako nową osobę',
          accent: true,
          onTap: () => unawaited(_newPerson()),
        ),
      );
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        ),
      );
    }
    if (!_whoArea) return const SizedBox.shrink();
    final List<PersonOption> recent = recentPersons(_data.people, chosen);
    final List<PeopleShortcut> shortcuts = pairsAndGroups(
      _data.pairs,
      _data.groups,
      chosen,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (recent.isNotEmpty) ...[
          _sub(context, 'Ostatnio widziani'),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final PersonOption person in recent)
                ChoiceTile(
                  leading: InitialDisc(id: person.id, text: person.firstName),
                  label: shortName(person, everyone),
                  semanticsLabel: person.fullName,
                  onTap: () => _addPeople([person.id]),
                ),
            ],
          ),
        ],
        if (shortcuts.isNotEmpty) ...[
          _sub(context, 'Pary i\u00a0grupy'),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final s in shortcuts) _shortcutTile(context, p, s, everyone),
            ],
          ),
        ],
      ],
    );
  }

  Widget _shortcutTile(
    BuildContext context,
    FriendsheetPalette p,
    PeopleShortcut shortcut,
    List<PersonOption> everyone,
  ) {
    switch (shortcut) {
      case PairShortcut(:final PairOption pair):
        final PersonOption? a = _personById(pair.personAId),
            b = _personById(pair.personBId);
        if (a == null || b == null) return const SizedBox.shrink();
        return ChoiceTile(
          leading: OverlappingDiscs(
            ring: p.background,
            discs: [
              InitialDisc(id: a.id, text: a.firstName),
              InitialDisc(id: b.id, text: b.firstName),
            ],
          ),
          label: '${shortName(a, everyone)} i ${shortName(b, everyone)}',
          semanticsLabel: 'Para: ${a.fullName} i ${b.fullName}',
          onTap: () => _addPeople(pair.personIds),
        );
      case GroupShortcut(:final GroupOption group):
        final int n = group.memberIds.length;
        return ChoiceTile(
          leading: GroupDisc(id: group.id, icon: group.icon),
          label: group.name,
          trailing: Text(
            '·\u00a0$n',
            style: TextStyle(color: p.textMuted, fontWeight: FontWeight.w600),
          ),
          semanticsLabel:
              'Grupa ${group.name}, $n ${plural(n, 'osoba', 'osoby', 'osób')}, pokaż osoby',
          onTap: () => _openGroupOf(group),
        );
    }
  }

  void _openGroupOf(GroupOption g) {
    _keepNearTop(_whoField);
    setState(() {
      _openGroup = g;
      _who.clear();
    });
    _whoFocus.requestFocus();
  }

  Widget _newMark(Color color) => Text(
    '· nowa',
    style: TextStyle(color: color, fontWeight: FontWeight.w600),
  );

  /// #7–#9.
  Widget _whatSection(BuildContext context, FriendsheetPalette p) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      // Only to know whether focus is inside the area; without it the header and the field would merge into one node.
      includeSemantics: false,
      onFocusChange: (inside) {
        setState(() => _whatArea = inside);
        if (inside) _scrollToTop(_whatHeader);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(context, 'Co robiliście?', key: _whatHeader),
          if (_activities.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final ActivityOption activity in _activities)
                  ChoiceTile(
                    selected: true,
                    leading: ActivityDisc(
                      id: activity.id,
                      parentId: activity.parentId,
                      icon: activity.icon,
                    ),
                    label: activity.name,
                    trailing: activity.isNew ? _newMark(p.onSelected) : null,
                    semanticsLabel: activity.isNew
                        ? '${activity.name}, nowa aktywność'
                        : activity.name,
                    tapHint: 'usunąć',
                    onTap: () => setState(() => _activities.remove(activity)),
                  ),
              ],
            ),
          TextField(
            key: _whatField,
            controller: _what,
            focusNode: _whatFocus,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              hintText: 'Wpisz aktywność',
              hintMaxLines: 2,
              maintainHintSize: false,
              prefixIcon: Icon(Icons.search_rounded),
            ),
            onChanged: (text) {
              setState(() {});
              if (text.isNotEmpty) _keepNearTop(_whatField);
            },
            onEditingComplete: _whatAction,
          ),
          TextFieldTapRegion(child: _belowWhat(context, p)),
        ],
      ),
    );
  }

  Widget _belowWhat(BuildContext context, FriendsheetPalette p) {
    final Set<int> chosen = _chosenActivities;
    final String q = _what.text;
    final List<ActivityOption> known = [
      ..._data.activities,
      ..._activities.where((a) => a.isNew),
    ];
    if (q.trim().isNotEmpty) {
      final ActivityOption? exact = activityNamed(known, q);
      // ISSUE-014: a new activity repeats no name — also of one that cannot be chosen (nowe-spotkanie.md #9).
      final String? inTreeOnly = exact == null
          ? activityNameMatch(_data.otherActivityNames, q)
          : null;
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final ActivityOption activity in searchActivities(
              _data.activities,
              q,
              chosen,
            ))
              SuggestionRow(
                leading: ActivityDisc(
                  id: activity.id,
                  parentId: activity.parentId,
                  icon: activity.icon,
                ),
                title: activity.name,
                subtitle: activity.parentName,
                onTap: () => _addActivity(activity),
              ),
            if (inTreeOnly != null)
              SuggestionRow(
                leading: Icon(Icons.block_rounded, color: p.textMuted),
                // The stored name, as the row of N10: the search folds Polish letters, the typed text may lack them.
                title:
                    '„${inTreeOnly.trim()}” jest już w\u00a0drzewie, ale nie do wyboru',
                onTap: null,
              )
            else if (exact == null)
              SuggestionRow(
                leading: Icon(Icons.add_circle_rounded, color: p.primary),
                title: 'Dodaj „${q.trim()}” jako nową aktywność',
                accent: true,
                onTap: _newActivity,
              )
            else if (chosen.contains(exact.id))
              SuggestionRow(
                leading: Icon(Icons.check_rounded, color: p.textMuted),
                title: '„${exact.name}” jest już wśród wybranych',
                onTap: null,
              ),
          ],
        ),
      );
    }
    if (!_whatArea) return const SizedBox.shrink();
    final List<ActivityOption> frequent = frequentActivities(
      _data.activities,
      chosen,
    );
    if (frequent.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sub(context, 'Częste'),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final ActivityOption activity in frequent)
              ChoiceTile(
                leading: ActivityDisc(
                  id: activity.id,
                  parentId: activity.parentId,
                  icon: activity.icon,
                ),
                label: activity.name,
                onTap: () => _addActivity(activity),
              ),
          ],
        ),
      ],
    );
  }

  /// #10.
  Widget _nameField() {
    final int length = _name.text.length;
    return TextField(
      controller: _name,
      focusNode: _nameFocus,
      keyboardType: TextInputType.text,
      textCapitalization: TextCapitalization.sentences,
      textInputAction: TextInputAction.next,
      minLines: 1,
      maxLines: 2,
      inputFormatters: const [Utf16LengthLimit(meetingNameMaxLength)],
      // The message under the field stays above the keyboard (ISSUE-008 review).
      scrollPadding: const EdgeInsets.fromLTRB(20, 20, 20, 72),
      decoration: InputDecoration(
        hintText: 'np. Planszówki u Testyny',
        hintMaxLines: 2,
        maintainHintSize: false,
        errorText: _nameError ? 'Wpisz nazwę spotkania.' : null,
        counterText: length >= 40 ? '$length/$meetingNameMaxLength' : null,
      ),
      onChanged: (value) => setState(() {
        if (value.trim().isNotEmpty) _nameError = false;
      }),
      onEditingComplete: _noteFocus.requestFocus,
    );
  }

  /// #11.
  Widget _noteField() => TextField(
    controller: _note,
    focusNode: _noteFocus,
    keyboardType: TextInputType.multiline,
    textCapitalization: TextCapitalization.sentences,
    minLines: 2,
    maxLines: 6,
    decoration: const InputDecoration(hintText: 'Kilka słów: co się działo?'),
    onChanged: (_) => setState(() {}),
  );

  /// #11a: the picked photos as 72 dp thumbnails — a tap takes one off — the progress while they are prepared,
  /// "Dodaj zdjęcia" and what went wrong.
  Widget _photoRow(BuildContext context, FriendsheetPalette p) {
    final ThemeData theme = Theme.of(context);
    final int waiting = _preparing - _prepared;
    final int n = _photos.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (n > 0 || waiting > 0)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (int i = 0; i < n; i++)
                  PhotoThumbnail(
                    file: _photos[i].file(widget.photos!),
                    size: 72,
                    label: 'Zdjęcie ${i + 1} z\u00a0$n',
                    hint: 'usunąć z\u00a0wyboru',
                    badge: true,
                    onTap: _saving || _saved ? null : () => _removePhoto(i),
                  ),
                for (int i = 0; i < waiting; i++)
                  ExcludeSemantics(
                    child: Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        color: p.surface,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      alignment: Alignment.center,
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 3,
                          color: p.primary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (_preparing > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                    strokeWidth: 3,
                    color: p.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Przygotowuję zdjęcia: ${_prepared < _preparing ? _prepared + 1 : _preparing} z\u00a0$_preparing…',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: p.textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          // The icon under the labels' left edge, as "Dopisz notatkę" on the meeting's screen: the screen's margin is
          // already 16 dp, so the button's own 12 dp go to 4.
          child: TextButton.icon(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.fromLTRB(4, 0, 12, 0),
            ),
            onPressed: _preparing > 0 || _saving || _saved
                ? null
                : () => unawaited(_addPhotos()),
            icon: const Icon(Icons.add_photo_alternate_rounded, size: 20),
            label: const Text('Dodaj zdjęcia'),
          ),
        ),
        if (_photoProblem != null)
          Semantics(
            liveRegion: true,
            child: Text(
              _photoProblem!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }

  /// #11a: the system window, then every photo prepared on its own — a failed one does not stop the rest, a full phone
  /// does (zdjecia.md #Z4, #Z6).
  Future<void> _addPhotos() async {
    final PhotoServices? services = widget.photos;
    if (services == null) return;
    final List<File> picked = await services.picker.pickMany();
    if (picked.isEmpty || !mounted) return;
    setState(() {
      _preparing = picked.length;
      _prepared = 0;
      _photoProblem = null;
    });
    final Map<PhotoFailure, int> failed = {};
    for (final File file in picked) {
      try {
        if (!failed.containsKey(PhotoFailure.noSpace)) {
          final File staged = await services.store.prepare(file);
          if (mounted && !_saved) {
            setState(() => _photos.add(_PickedPhoto(staged)));
          } else {
            await _deleteStaged(staged);
          }
        }
      } on PhotoPreparationFailed catch (e) {
        failed[e.reason] = (failed[e.reason] ?? 0) + 1;
      } on Object {
        failed[PhotoFailure.failed] = (failed[PhotoFailure.failed] ?? 0) + 1;
      } finally {
        await services.picker.discard(file);
        if (mounted) setState(() => _prepared++);
      }
    }
    if (!mounted) return;
    setState(() {
      _preparing = 0;
      _photoProblem = addProblem(failed);
    });
  }

  void _removePhoto(int i) {
    final _PickedPhoto photo = _photos[i];
    setState(() => _photos.removeAt(i));
    if (photo.placed == null) unawaited(_deleteStaged(photo.staged));
  }

  /// #12.
  Widget _moreSection(BuildContext context, FriendsheetPalette p) {
    final ThemeData theme = Theme.of(context);
    final int i = meetingWeights.indexOf(_weight);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Divider(height: 1, color: p.divider),
        InkWell(
          onTap: () => setState(() => _more = !_more),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _more ? 'Mniej' : 'Więcej: waga $_weight',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: p.textMuted,
                    ),
                  ),
                ),
                Icon(
                  _more ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                  color: p.primary,
                ),
              ],
            ),
          ),
        ),
        if (_more) ...[
          Row(
            children: [
              Expanded(child: Text('Waga', style: theme.textTheme.titleMedium)),
              IconButton(
                icon: const Icon(Icons.remove_circle_rounded, size: 28),
                color: p.primary,
                tooltip: 'Mniejsza waga',
                onPressed: i > 0
                    ? () => setState(() => _weight = meetingWeights[i - 1])
                    : null,
              ),
              Semantics(
                liveRegion: true,
                label: 'Waga $_weight',
                child: ExcludeSemantics(
                  child: SizedBox(
                    width: 32,
                    child: Text(
                      '$_weight',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.add_circle_rounded, size: 28),
                color: p.primary,
                tooltip: 'Większa waga',
                onPressed: i < meetingWeights.length - 1
                    ? () => setState(() => _weight = meetingWeights[i + 1])
                    : null,
              ),
            ],
          ),
          Text(
            'Jak ważne było spotkanie.',
            style: theme.textTheme.bodySmall?.copyWith(color: p.textMuted),
          ),
        ],
      ],
    );
  }

  /// #12a and #12b.
  Widget _saveBar(BuildContext context, FriendsheetPalette p) {
    final List<String> missing = _missing;
    // E8: in the edit mode "Bez zmian." until something changed.
    final bool changed = _changed;
    final String? why = !changed
        ? 'Bez zmian.'
        : missing.isNotEmpty
        ? 'Brakuje: ${missing.join(', ')}'
        : _preparing > 0
        ? 'Przygotowuję zdjęcia'
        : null;
    final String label = _isEdit ? 'Zapisz zmiany' : 'Zapisz spotkanie';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.background,
        border: Border(top: BorderSide(color: p.divider, width: 2)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_saveError != null) ...[
              WarningBox([_saveError!]),
              const SizedBox(height: 8),
            ],
            if (why != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6, left: 2),
                // The button says it to the screen reader.
                child: ExcludeSemantics(
                  child: Text(
                    why,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: p.textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            LipButton.filled(
              label: label,
              semanticsLabel: why == null ? null : '$label. $why',
              onPressed:
                  changed &&
                      missing.isEmpty &&
                      _preparing == 0 &&
                      !_saving &&
                      !_saved
                  ? () => unawaited(_save())
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  /// #13: from the bottom, at once when animations are off.
  Widget _savedPanel(BuildContext context, FriendsheetPalette p) {
    final ThemeData theme = Theme.of(context);
    final bool still = MediaQuery.disableAnimationsOf(context);
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: !_saved,
        child: AnimatedSlide(
          offset: _saved ? Offset.zero : const Offset(0, 1.05),
          duration: still ? Duration.zero : const Duration(milliseconds: 300),
          curve: Curves.easeOut,
          child: Visibility(
            visible: _saved,
            maintainState: true,
            maintainAnimation: true,
            maintainSize: true,
            child: Container(
              color: p.savedPanel,
              padding: EdgeInsets.fromLTRB(
                16,
                14,
                16,
                12 + MediaQuery.viewPaddingOf(context).bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    liveRegion: true,
                    label: 'Zapisane. $_savedSummary',
                    child: ExcludeSemantics(
                      child: Row(
                        children: [
                          Icon(
                            Icons.check_circle_rounded,
                            size: 44,
                            color: p.onSavedPanel,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Zapisane!',
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    color: p.onSavedPanel,
                                    fontSize: 21,
                                  ),
                                ),
                                Text(
                                  _savedSummary,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: p.onSavedPanel,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  LipButton.filled(
                    label: 'Dalej',
                    onPressed: _saved ? _leave : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _capitalised(String text) =>
    text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);

/// A photo picked on "Nowe spotkanie" (#11a): its prepared copy, and — once a save moved it in — its path in the media
/// directory.
class _PickedPhoto {
  _PickedPhoto(this.staged);

  final File staged;
  String? placed;

  File file(PhotoServices services) =>
      placed == null ? staged : File('${services.mediaDir.path}/$placed');
}

Future<void> _deleteStaged(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } on FileSystemException {
    // The start empties the staging directory anyway.
  }
}
