import 'dart:convert';

import 'figure.dart';

// A person's looks as they are stored (ISSUE-033, vault 04_ARCHITECTURE/decisions/ADR-007): every choice by its name,
// colours too, one JSON object with the keys in a fixed order — the same looks are always the same text, so "Cofnij"
// gives the same data fingerprint. A name is a promise to the data: it may be added to a list, never renamed or given
// to another drawing.

/// The names of the colours, in the order of [skins], [hairs], [cloths] and [trousers] (figure.dart).
const List<String> skinNames = [
  'porcelain',
  'fair',
  'tan',
  'brown',
  'dark',
  'deep',
];

const List<String> hairNames = [
  'black',
  'darkBrown',
  'brown',
  'ginger',
  'darkBlond',
  'lightBlond',
  'grey',
  'white',
  'pink',
  'blue',
];

const List<String> clothNames = [
  'red',
  'orange',
  'yellow',
  'green',
  'teal',
  'blue',
  'navy',
  'violet',
  'pink',
  'brown',
  'white',
  'graphite',
];

const List<String> trousersNames = [
  'grey',
  'denim',
  'black',
  'beige',
  'olive',
  'maroon',
];

/// How a person looks: the figure's shape and its colours.
class AvatarLook {
  AvatarLook({this.shape = const Shape(), this.colours = const Colours()});

  /// What the creator starts from for person [id] without an avatar: the plain figure, its shirt taken in turn by the
  /// id, so two new avatars do not look the same.
  factory AvatarLook.startFor(int id) =>
      AvatarLook(colours: Colours(cloth: id.abs() % cloths.length));

  /// The stored text. Null when it is not an object of this shape: the person keeps the initial. A name not known here
  /// or a missing choice takes the default one.
  static AvatarLook? decode(String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return null;
    }
    if (json is! Map<String, Object?>) return null;
    final Map<String, Object?> stored = json;
    T choice<T extends Enum>(String key, List<T> values, T otherwise) {
      for (final T v in values) {
        if (v.name == stored[key]) return v;
      }
      return otherwise;
    }

    int colour(String key, List<String> names, int otherwise) {
      final int at = names.indexWhere((n) => n == stored[key]);
      return at < 0 ? otherwise : at;
    }

    const Shape s = Shape();
    const Colours c = Colours();
    return AvatarLook(
      shape: Shape(
        hair: choice('hair', Hair.values, s.hair),
        beard: choice('beard', Beard.values, s.beard),
        glasses: choice('glasses', Glasses.values, s.glasses),
        hat: choice('hat', Hat.values, s.hat),
        outfit: choice('outfit', Outfit.values, s.outfit),
        height: choice('height', FigureHeight.values, s.height),
        build: choice('build', FigureBuild.values, s.build),
      ),
      colours: Colours(
        skin: colour('skin', skinNames, c.skin),
        hair: colour('hairColour', hairNames, c.hair),
        cloth: colour('outfitColour', clothNames, c.cloth),
        trousers: colour('trousers', trousersNames, c.trousers),
        hat: colour('hatColour', clothNames, c.hat),
      ),
    );
  }

  final Shape shape;
  final Colours colours;

  /// The text the database keeps — also the key of the drawings kept in memory (avatar_view.dart).
  late final String text = jsonEncode({
    'hair': shape.hair.name,
    'hairColour': hairNames[colours.hair],
    'skin': skinNames[colours.skin],
    'beard': shape.beard.name,
    'glasses': shape.glasses.name,
    'hat': shape.hat.name,
    'hatColour': clothNames[colours.hat],
    'outfit': shape.outfit.name,
    'outfitColour': clothNames[colours.cloth],
    'trousers': trousersNames[colours.trousers],
    'height': shape.height.name,
    'build': shape.build.name,
  });

  AvatarLook copyWith({
    Hair? hair,
    int? hairColour,
    int? skin,
    Beard? beard,
    Glasses? glasses,
    Hat? hat,
    int? hatColour,
    Outfit? outfit,
    int? outfitColour,
    int? trousers,
    FigureHeight? height,
    FigureBuild? build,
  }) => AvatarLook(
    shape: Shape(
      hair: hair ?? shape.hair,
      beard: beard ?? shape.beard,
      glasses: glasses ?? shape.glasses,
      hat: hat ?? shape.hat,
      outfit: outfit ?? shape.outfit,
      height: height ?? shape.height,
      build: build ?? shape.build,
    ),
    colours: Colours(
      skin: skin ?? colours.skin,
      hair: hairColour ?? colours.hair,
      cloth: outfitColour ?? colours.cloth,
      trousers: trousers ?? colours.trousers,
      hat: hatColour ?? colours.hat,
    ),
  );

  @override
  bool operator ==(Object other) => other is AvatarLook && other.text == text;

  @override
  int get hashCode => text.hashCode;
}
