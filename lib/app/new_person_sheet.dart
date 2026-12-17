import 'dart:async';

import 'package:flutter/material.dart';

import '../meetings/meeting_writer.dart';
import '../meetings/search.dart';
import 'lip_button.dart';
import 'theme.dart';

/// What the "Nowa osoba" sheet decided.
sealed class NewPersonResult {
  const NewPersonResult();
}

/// The person already in the journal: "Wybierz ją" on "Nowe spotkanie", "Otwórz ją" on the list of people.
class PickExisting extends NewPersonResult {
  const PickExisting(this.id);

  final int id;
}

/// A new person to write with the meeting (nowe-spotkanie.md: written together with it, never before).
class CreateNew extends NewPersonResult {
  const CreateNew(this.person);

  final NewPerson person;
}

/// A new person already written by the sheet's [NewPersonSheet.create] (the list of people, lista-osob.md #LO9).
class CreatedPerson extends NewPersonResult {
  const CreatedPerson(this.id);

  final int id;
}

/// #15 of nowe-spotkanie.md and #LO9 of lista-osob.md: a new person. The same first and last name as someone's (case
/// and Polish letters aside) needs a nickname (the first version's rule) — or the button below the sentence takes the
/// one already in the journal ([existingLabel]: "Wybierz ją" — decision N4; "Otwórz ją" — LO-e).
///
/// Without [create] the sheet hands the person back ([CreateNew]) and "Nowe spotkanie" writes them with the meeting.
/// With it (the list of people) the sheet writes them itself, and a failed write stays in the sheet with what was typed.
class NewPersonSheet extends StatefulWidget {
  const NewPersonSheet({
    super.key,
    required this.firstName,
    required this.lastName,
    required this.everyone,
    this.existingLabel = 'Wybierz ją',
    this.create,
    this.autofocus = false,
  });

  final String firstName;
  final String lastName;
  final List<PersonOption> everyone;
  final String existingLabel;
  final Future<int> Function(NewPerson person)? create;

  /// The first name active at once, with the keyboard (lista-osob.md #LO9).
  final bool autofocus;

  @override
  State<NewPersonSheet> createState() => _NewPersonSheetState();
}

class _NewPersonSheetState extends State<NewPersonSheet> {
  late final TextEditingController _first = TextEditingController(
    text: widget.firstName,
  );
  late final TextEditingController _last = TextEditingController(
    text: widget.lastName,
  );
  final TextEditingController _nick = TextEditingController();
  bool _busy = false;
  String? _failure;

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _nick.dispose();
    super.dispose();
  }

  Future<void> _add(NewPerson person) async {
    final Future<int> Function(NewPerson)? create = widget.create;
    if (create == null) {
      Navigator.of(context).pop(CreateNew(person));
      return;
    }
    setState(() {
      _busy = true;
      _failure = null;
    });
    final int id;
    try {
      id = await create(person);
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _failure = 'Nie dodano osoby. Spróbuj jeszcze raz.';
        });
      }
      return;
    }
    if (mounted) Navigator.of(context).pop(CreatedPerson(id));
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final PersonOption? twin = personNamed(
      widget.everyone,
      _first.text,
      _last.text,
    );
    final bool valid =
        _first.text.trim().isNotEmpty &&
        (twin == null || _nick.text.trim().isNotEmpty);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The title with "Zamknij", as every sheet of the app (spotkanie.md #P10; przegląd `ui` 2026-12-17).
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      'Nowa osoba',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Zamknij',
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _first,
              autofocus: widget.autofocus,
              readOnly: _busy,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Imię'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _last,
              readOnly: _busy,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Nazwisko · można zostawić puste',
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (twin != null) ...[
              const SizedBox(height: 12),
              // Plain text, not the blue of a choice (ui review): it tells, it is not chosen.
              Text(
                'Taka osoba już jest: ${twin.fullName} (${personHint(twin)}).',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: p.text,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _busy
                      ? null
                      : () => Navigator.of(context).pop(PickExisting(twin.id)),
                  child: Text(widget.existingLabel),
                ),
              ),
              TextField(
                controller: _nick,
                readOnly: _busy,
                decoration: const InputDecoration(
                  labelText: 'Ksywka — żeby ich odróżnić',
                ),
                onChanged: (_) => setState(() {}),
              ),
            ],
            const SizedBox(height: 16),
            LipButton.filled(
              label: 'Dodaj',
              onPressed: valid && !_busy
                  ? () => unawaited(
                      _add(
                        NewPerson(
                          firstName: _first.text.trim(),
                          lastName: _last.text.trim().isEmpty
                              ? null
                              : _last.text.trim(),
                          nickname: twin == null || _nick.text.trim().isEmpty
                              ? null
                              : _nick.text.trim(),
                        ),
                      ),
                    )
                  : null,
            ),
            if (_failure != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _failure!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
