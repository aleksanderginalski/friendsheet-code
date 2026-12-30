import 'dart:convert';

// The list made at the kickoff (vault RECON.md, ISSUE-018 → Technical Notes): one row for every photo in the folder,
// with the day it was taken and the meeting it most likely belongs to. Columns, separated by semicolons:
// plik; data zdjecia; skad data; pewnosc; data spotkania; spotkanie; osoby; id spotkania.

/// How sure the list is — what happens to the photo without the author.
enum Certainty {
  /// Goes in by itself.
  sure,

  /// The list proposes a meeting, the author decides.
  proposed,

  /// No meeting or no day known: only what the author picks.
  unknown,
}

class ListedPhoto {
  const ListedPhoto({
    required this.file,
    required this.day,
    required this.certainty,
    required this.meetingId,
    required this.meetingDay,
  });

  /// The file's name inside the folder.
  final String file;

  /// `YYYY-MM-DD`, or null when the list knows no day.
  final String? day;
  final Certainty certainty;

  /// The meeting's id from the first version, or null.
  final String? meetingId;
  final String? meetingDay;
}

/// The list is not the table this tool knows. [message] names the column, never a value.
class PhotoListException implements Exception {
  const PhotoListException(this.message);

  final String message;

  @override
  String toString() => 'PhotoListException: $message';
}

/// Reads the list from the bytes of its file (UTF-8, with or without a byte-order mark).
List<ListedPhoto> readPhotoList(List<int> bytes) {
  final List<List<String>> rows = parseTable(
    utf8.decode(bytes).replaceFirst('\u{FEFF}', ''),
  );
  if (rows.isEmpty) throw const PhotoListException('spis jest pusty');
  final List<String> header = [for (final String c in rows.first) c.trim()];
  int column(String name) {
    final int i = header.indexOf(name);
    if (i < 0) throw PhotoListException('w spisie nie ma kolumny „$name”');
    return i;
  }

  final int file = column('plik'),
      day = column('data zdjecia'),
      certainty = column('pewnosc'),
      meetingDay = column('data spotkania'),
      meeting = column('id spotkania');
  final List<ListedPhoto> photos = [];
  for (int i = 1; i < rows.length; i++) {
    final List<String> r = rows[i];
    if (r.length == 1 && r.single.trim().isEmpty) continue;
    if (r.length != header.length) {
      throw PhotoListException(
        'wiersz ${i + 1} ma ${r.length} pól zamiast ${header.length}',
      );
    }
    String? value(int c) => r[c].trim().isEmpty ? null : r[c].trim();
    final String? id = value(meeting);
    final String word = r[certainty].trim().toUpperCase();
    photos.add(
      ListedPhoto(
        file: r[file],
        day: value(day),
        certainty: id == null
            ? Certainty.unknown
            : word.startsWith('PEWNE')
            ? Certainty.sure
            : Certainty.proposed,
        meetingId: id,
        meetingDay: value(meetingDay),
      ),
    );
  }
  return photos;
}

/// A table with `;` between fields and `"` around a field that needs it (doubled inside).
List<List<String>> parseTable(String text) {
  final List<List<String>> rows = [];
  List<String> row = [];
  final StringBuffer field = StringBuffer();
  bool quoted = false;
  void endField() {
    row.add(field.toString());
    field.clear();
  }

  for (int i = 0; i < text.length; i++) {
    final String c = text[i];
    if (quoted) {
      if (c != '"') {
        field.write(c);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        field.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"' && field.isEmpty) {
      quoted = true;
    } else if (c == ';') {
      endField();
    } else if (c == '\n') {
      endField();
      rows.add(row);
      row = [];
    } else if (c != '\r') {
      field.write(c);
    }
  }
  if (field.isNotEmpty || row.isNotEmpty) {
    endField();
    rows.add(row);
  }
  return rows;
}
