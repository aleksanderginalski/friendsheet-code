import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'approval_page.dart';
import 'package_builder.dart';
import 'photo_folder.dart';
import 'photo_list.dart';

// The approval page's server (ISSUE-018): real photos and names, so it answers only on this computer (127.0.0.1), only
// under an address with a random word in it, and only to a browser that asked for exactly that address — a web page
// open next to it can neither read it nor send it a decision.

class ApprovalServer {
  ApprovalServer._(this._server, this._folder, this._output, this._token);

  final HttpServer _server;
  final PhotoFolder _folder;
  final Directory _output;
  final String _token;
  int _done = 0, _all = 0;
  bool _building = false;

  /// Decisions are written one after another: two quick ones must not write the same file at once.
  Future<void> _writing = Future.value();

  Uri get address => Uri.parse('http://127.0.0.1:${_server.port}/$_token/');

  static Future<ApprovalServer> start(
    PhotoFolder folder,
    Directory output,
  ) async {
    final Random random = Random.secure();
    final String token = [
      for (int i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    final ApprovalServer server = ApprovalServer._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      folder,
      output,
      token,
    );
    server._server.listen((r) => unawaited(server._answer(r)));
    return server;
  }

  Future<void> close() => _server.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    final HttpResponse response = request.response;
    response.headers
      ..set('Cache-Control', 'no-store')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('Referrer-Policy', 'no-referrer')
      ..set(
        'Content-Security-Policy',
        "default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; frame-ancestors 'none'",
      );
    try {
      final String host = '127.0.0.1:${_server.port}';
      final List<String> path = request.uri.pathSegments;
      final String? origin = request.headers.value('origin');
      if (request.headers.value('host') != host ||
          (origin != null && origin != 'http://$host') ||
          path.isEmpty ||
          path.first != _token) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      switch ((request.method, path.skip(1).toList())) {
        case ('GET', ['']):
          response.headers.contentType = ContentType.html;
          response.write(approvalPage);
        case ('GET', ['data']):
          _json(response, _data());
        case ('GET', ['progress']):
          _json(response, {'done': _done, 'all': _all});
        case ('GET', ['photo', final String index]):
          final ListedPhoto? photo = _photo(int.tryParse(index));
          if (photo == null) {
            response.statusCode = HttpStatus.notFound;
          } else {
            response.headers.contentType = ContentType(
              'image',
              photo.file.toLowerCase().endsWith('.png') ? 'png' : 'jpeg',
            );
            await response.addStream(_folder.fileOf(photo).openRead());
          }
        case ('GET', ['font', final String name])
            when RegExp(r'^Nunito-[A-Za-z]+\.ttf$').hasMatch(name):
          final File font = File('assets/fonts/$name');
          if (await font.exists()) {
            response.headers.contentType = ContentType('font', 'ttf');
            await response.addStream(font.openRead());
          } else {
            response.statusCode = HttpStatus.notFound;
          }
        case ('POST', ['decision']):
          await _decision(request);
        case ('POST', ['build']):
          await _build(response);
        default:
          response.statusCode = HttpStatus.notFound;
      }
    } on Object {
      // Never the error's text: it could quote a file name.
      try {
        response.statusCode = HttpStatus.internalServerError;
      } on Object {
        // The answer has begun already.
      }
    } finally {
      await response.close();
    }
  }

  void _json(HttpResponse response, Object body) {
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(body));
  }

  ListedPhoto? _photo(int? index) =>
      index == null || index < 0 || index >= _folder.photos.length
      ? null
      : _folder.photos[index];

  Map<String, Object?> _data() {
    final List<FolderMeeting> meetings = _folder.meetings.values.toList()
      ..sort((a, b) => b.day.compareTo(a.day));
    return {
      'photos': [
        for (int i = 0; i < _folder.photos.length; i++)
          {
            'i': i,
            'file': _folder.photos[i].file,
            'day': _folder.photos[i].day,
            'certainty': _folder.certaintyOf(_folder.photos[i]).name,
            'proposal': _folder.photos[i].meetingId,
            'decided': _folder.decisionOf(_folder.photos[i]) != null,
            'meeting': switch (_folder.decisionOf(_folder.photos[i])) {
              GoesTo(:final String meetingId) => meetingId,
              _ => null,
            },
          },
      ],
      'meetings': [
        for (final FolderMeeting m in meetings)
          {'id': m.legacyId, 'day': m.day, 'name': m.name, 'people': m.people},
      ],
    };
  }

  Future<void> _decision(HttpRequest request) async {
    final Object? body = jsonDecode(await utf8.decoder.bind(request).join());
    final ListedPhoto? photo = body is Map<String, Object?>
        ? _photo(body['photo'] is int ? body['photo']! as int : null)
        : null;
    if (body is! Map<String, Object?> || photo == null) {
      request.response.statusCode = HttpStatus.badRequest;
      return;
    }
    final Decision? decision = body['clear'] == true
        ? null
        : body['meeting'] is String
        ? GoesTo(body['meeting']! as String)
        : const Skipped();
    final Future<void> write = _writing.then(
      (_) => _folder.decide(photo, decision),
    );
    // A failed write must not block the next one; the page hears about its own.
    _writing = write.then((_) {}, onError: (Object _) {});
    await write;
    _json(request.response, {'ok': true});
  }

  Future<void> _build(HttpResponse response) async {
    if (_building) {
      response.statusCode = HttpStatus.conflict;
      return;
    }
    _building = true;
    try {
      final List<({File file, String meetingLegacyId})> chosen = _folder
          .chosen();
      _done = 0;
      _all = chosen.length;
      final BuiltPackage built = await buildPhotoPackage(
        chosen,
        _output,
        now: DateTime.now(),
        onProgress: (n) => _done = n,
      );
      _json(response, {
        'photos': built.photos,
        'unreadable': built.unreadable,
        'megabytes': (await built.file.length() / 1e6).round(),
        'path': built.file.absolute.path,
      });
    } finally {
      _building = false;
    }
  }
}
