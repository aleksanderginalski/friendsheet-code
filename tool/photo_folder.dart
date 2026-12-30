// Photos from a folder on the computer into the journal (ISSUE-018; vault 05_DESIGN/paczka-z-komputera.md):
//
//   dart run tool/photo_folder.dart <copy.json> <list.csv> <folder with photos> <output folder>
//
// Opens a page on this computer: the photos the list is sure of go in by themselves, the rest waits for the author's
// word. "Zbuduj paczkę" writes `paczka-zdjec-<day>.tar` into the output folder; the author carries it to the phone by
// cable and loads it in the app ("Stan danych" → "Wczytaj paczkę zdjęć"). The photos and the list are only read.
//
// Everything here is real: the output folder must lie outside every repo (friendsheet-agents personal-data.md), and
// this tool prints numbers, never a name.
import 'dart:io';

import 'photo_folder/approval_server.dart';
import 'photo_folder/photo_folder.dart';
import 'photo_folder/photo_list.dart';

Future<void> main(List<String> args) async {
  if (args.length != 4) {
    stderr.writeln(
      'usage: dart run tool/photo_folder.dart <copy.json> <list.csv> <folder with photos> <output folder>',
    );
    exitCode = 64;
    return;
  }
  final Directory output = Directory(args[3]);
  if (isInsideRepo(output)) {
    stderr.writeln('Folder na paczkę musi leżeć poza repozytorium.');
    exitCode = 64;
    return;
  }
  final PhotoFolder folder;
  try {
    folder = await PhotoFolder.open(
      copy: File(args[0]),
      list: File(args[1]),
      photos: Directory(args[2]),
      output: output,
    );
  } on PhotoListException catch (e) {
    stderr.writeln(e.message);
    exitCode = 1;
    return;
  }
  int count(Certainty c) =>
      folder.photos.where((p) => folder.certaintyOf(p) == c).length;
  stdout.writeln(
    'Zdjęcia: ${folder.photos.length} — pewne ${count(Certainty.sure)}, '
    'do zatwierdzenia ${count(Certainty.proposed)}, bez spotkania ${count(Certainty.unknown)}. '
    'W spisie bez pliku: ${folder.missingFiles}, w folderze poza spisem: ${folder.unlistedFiles}.',
  );
  final ApprovalServer server = await ApprovalServer.start(folder, output);
  stdout.writeln('Strona: ${server.address}');
  stdout.writeln('Zostaw to okno otwarte. Koniec: Ctrl+C.');
  if (Platform.isWindows) {
    await Process.start('rundll32', [
      'url.dll,FileProtocolHandler',
      '${server.address}',
    ], mode: ProcessStartMode.detached);
  }
}

/// Whether [folder] lies in a git repository — this one or any other.
bool isInsideRepo(Directory folder) {
  Directory at = folder.absolute;
  while (true) {
    if (FileSystemEntity.typeSync('${at.path}/.git') !=
        FileSystemEntityType.notFound) {
      return true;
    }
    final Directory up = at.parent;
    if (up.path == at.path) return false;
    at = up;
  }
}
