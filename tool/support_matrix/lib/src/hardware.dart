/// What a row asks of the processor it runs on (`hardware`): the words, how the
/// asks of a check, a value and a row join, what share of the counted processors
/// meets them, and what is wrong or worth saying about an ask. Every name of a
/// processor, maker and flag comes from the table of places.
library;

import 'places.dart';
import 'types.dart';

/// The traits a processor is asked for by.
const List<String> _traits = <String>['maker', 'speed', 'has', 'lacks', 'model'];

/// The share of the counted draws under which a must is refused.
const double _rare = 0.10;

/// The limit in minutes under which a wish costs more than it can save.
const int _shortest = 30;

/// One ask: the musts, and in [prefer] the wishes.
class Hardware {
  /// Creates an ask.
  const Hardware({
    this.maker = const <String>[],
    this.speed,
    this.has = const <String>[],
    this.lacks = const <String>[],
    this.model = const <String>[],
    this.prefer,
  });

  /// The makers, any one of which meets it; empty for any.
  final List<String> maker;

  /// `fast` or `slow`, or null.
  final String? speed;

  /// The flags and levels that must all be there.
  final List<String> has;

  /// The flags and levels none of which may be there.
  final List<String> lacks;

  /// Texts of the processor's name, any one of which meets it; empty for any.
  final List<String> model;

  /// What is wished for and never makes a row red; null for none.
  final Hardware? prefer;

  /// Whether no trait is a must.
  bool get noMust =>
      maker.isEmpty && speed == null && has.isEmpty && lacks.isEmpty && model.isEmpty;

  /// Whether nothing at all is asked.
  bool get isEmpty => noMust && prefer == null;

  /// The musts as words, `maker=intel speed=slow`: a trait with one value
  /// among several is joined by `,`, each of `has` and `lacks` by `,`, each
  /// of `model` by `|` with `_` for a space.
  String words() => <String>[
        if (maker.isNotEmpty) 'maker=${maker.join(',')}',
        if (speed != null) 'speed=$speed',
        if (has.isNotEmpty) 'has=${has.join(',')}',
        if (lacks.isNotEmpty) 'lacks=${lacks.join(',')}',
        if (model.isNotEmpty) 'model=${model.map((String m) => m.replaceAll(' ', '_')).join('|')}',
      ].join(' ');

  /// The musts as a person reads them, `maker intel, speed slow`.
  String phrase() => <String>[
        if (maker.isNotEmpty) 'maker ${maker.join(' or ')}',
        if (speed != null) 'speed $speed',
        if (has.isNotEmpty) 'has ${has.join(' and ')}',
        if (lacks.isNotEmpty) 'lacks ${lacks.join(' and ')}',
        if (model.isNotEmpty) 'model ${model.join(' or ')}',
      ].join(', ');
}

/// The flags of every level of [places], and the levels: the words `has` and
/// `lacks` take.
Set<String> hardwareWords(Places places) => <String>{
      for (final List<String> flags in places.levels.values) ...flags,
      ...places.levels.keys,
    };

/// The makers the table counted.
List<String> _makers(Places places) =>
    <String>{for (final Processor p in places.processors.values) p.maker}.toList()..sort();

/// The ask of [node] at [path]: a map of the traits, with the wishes under
/// `prefer` unless [claim], the ask of a value that comes from the runner.
Hardware parseHardware(Object? node, String path, Places places, {bool claim = false}) {
  if (node is! Map<String, Object?>) {
    throw FormatException(
        '$path: must be a map; write hardware: { speed: fast }, or { prefer: { speed: fast } } to take any when none comes');
  }
  if (node.isEmpty) {
    throw FormatException('$path: is empty');
  }
  Hardware? prefer;
  if (node.containsKey('prefer')) {
    if (claim) {
      throw FormatException('$path.prefer: a value that comes from the runner is a claim; it has no prefer');
    }
    final Object? wished = node['prefer'];
    if (wished is Map<String, Object?> && wished.containsKey('prefer')) {
      throw FormatException('$path.prefer.prefer: is not a known key');
    }
    prefer = _traitsOf(wished, '$path.prefer', places);
    if (prefer.speed == 'slow') {
      throw FormatException('$path.prefer.speed: slow is asked for to prove something, so it is a must; write it outside prefer');
    }
  }
  final Hardware musts = _traitsOf(
      <String, Object?>{
        for (final MapEntry<String, Object?> e in node.entries)
          if (e.key != 'prefer') e.key: e.value,
      },
      path,
      places,
      empty: prefer != null);
  if (prefer != null) {
    for (final (String, bool, bool) both in <(String, bool, bool)>[
      ('maker', musts.maker.isNotEmpty, prefer.maker.isNotEmpty),
      ('speed', musts.speed != null, prefer.speed != null),
      ('has', musts.has.isNotEmpty, prefer.has.isNotEmpty),
      ('lacks', musts.lacks.isNotEmpty, prefer.lacks.isNotEmpty),
      ('model', musts.model.isNotEmpty, prefer.model.isNotEmpty),
    ]) {
      if (both.$2 && both.$3) {
        throw FormatException('$path.prefer.${both.$1}: ${both.$1} is asked for above already; a trait is a must or a wish, never both');
      }
    }
  }
  return Hardware(
      maker: musts.maker,
      speed: musts.speed,
      has: musts.has,
      lacks: musts.lacks,
      model: musts.model,
      prefer: prefer);
}

Hardware _traitsOf(Object? node, String path, Places places, {bool empty = false}) {
  if (node is! Map<String, Object?>) {
    throw FormatException('$path: must be a map of maker, speed, has, lacks and model');
  }
  if (node.isEmpty && !empty) {
    throw FormatException('$path: is empty');
  }
  for (final String key in node.keys) {
    if (!_traits.contains(key)) {
      throw FormatException('$path.$key: is not a known key; hardware is asked for by maker, speed, has, lacks and model');
    }
  }
  List<String> list(String key) {
    final Object? value = node[key];
    if (value == null) {
      return const <String>[];
    }
    final List<Object?> items = value is List<Object?> ? value : <Object?>[value];
    if (items.isEmpty || items.any((Object? i) => i is! String || i.trim().isEmpty)) {
      throw FormatException('$path.$key: is a word or a list of words');
    }
    return items.cast<String>();
  }

  final List<String> maker = list('maker');
  for (final String m in maker) {
    if (!_makers(places).contains(m)) {
      throw FormatException('$path.maker: "$m" is not a maker (${_makers(places).join(', ')})');
    }
  }
  String? speed;
  if (node.containsKey('speed')) {
    final Object? value = node['speed'];
    if (value is List<Object?>) {
      throw FormatException('$path.speed: takes one word; every processor ci measured is fast or slow');
    }
    if (value != 'fast' && value != 'slow') {
      throw FormatException('$path.speed: "$value" is not a speed (fast, slow)');
    }
    speed = value! as String;
  }
  final Set<String> words = hardwareWords(places);
  for (final String key in <String>['has', 'lacks']) {
    for (final String word in list(key)) {
      if (!words.contains(word)) {
        throw FormatException(
            '$path.$key: "$word" is no flag of a processor ci has seen; the words are ${(words.toList()..sort()).join(', ')}');
      }
    }
  }
  final List<String> has = list('has');
  final List<String> lacks = list('lacks');
  for (final String word in lacks) {
    if (has.contains(word)) {
      throw FormatException('$path.lacks: "$word" is in has too');
    }
  }
  final List<String> model = list('model');
  for (final String m in model) {
    if (m.contains(RegExp(r'[_|"\\,=]'))) {
      throw FormatException('$path.model: "$m" holds a character a processor\'s name does not');
    }
  }
  return Hardware(maker: maker, speed: speed, has: has, lacks: lacks, model: model);
}

/// The asks of [sources], each with the words that name it ("the check", "the
/// value intel", "the row"), joined: the musts of all, the wishes of all, and a
/// trait that is a must somewhere is no wish. The second is what two of them ask
/// that cannot both hold, or null.
(Hardware, String?) joinHardware(List<(String, Hardware)> sources) {
  String? clash;
  final Map<String, (String, List<String>)> musts = <String, (String, List<String>)>{};
  final Map<String, (String, List<String>)> wishes = <String, (String, List<String>)>{};
  void add(Map<String, (String, List<String>)> into, String who, String trait, List<String> value, {bool union = false}) {
    if (value.isEmpty) {
      return;
    }
    final (String, List<String>)? had = into[trait];
    if (had == null) {
      into[trait] = (who, value);
      return;
    }
    if (union) {
      into[trait] = (had.$1, <String>{...had.$2, ...value}.toList());
      return;
    }
    if (had.$2.join('|') != value.join('|')) {
      clash ??= '${had.$1} asks $trait ${had.$2.join(' or ')} and $who asks $trait ${value.join(' or ')}';
    }
  }

  for (final (String, Hardware) source in sources) {
    for (final (Map<String, (String, List<String>)>, Hardware) part in <(Map<String, (String, List<String>)>, Hardware)>[
      (musts, source.$2),
      if (source.$2.prefer != null) (wishes, source.$2.prefer!),
    ]) {
      final Hardware ask = part.$2;
      add(part.$1, source.$1, 'maker', ask.maker);
      add(part.$1, source.$1, 'speed', <String>[if (ask.speed != null) ask.speed!]);
      add(part.$1, source.$1, 'has', ask.has, union: true);
      add(part.$1, source.$1, 'lacks', ask.lacks, union: true);
      add(part.$1, source.$1, 'model', ask.model);
    }
  }
  for (final String word in musts['lacks']?.$2 ?? const <String>[]) {
    if (musts['has']?.$2.contains(word) ?? false) {
      clash ??= '${musts['has']!.$1} asks has $word and ${musts['lacks']!.$1} asks lacks $word';
    }
  }
  Hardware? of(Map<String, (String, List<String>)> from) => from.isEmpty
      ? null
      : Hardware(
          maker: from['maker']?.$2 ?? const <String>[],
          speed: from['speed']?.$2.single,
          has: from['has']?.$2 ?? const <String>[],
          lacks: from['lacks']?.$2 ?? const <String>[],
          model: from['model']?.$2 ?? const <String>[],
        );
  wishes.removeWhere((String trait, _) => musts.containsKey(trait));
  final Hardware joined = of(musts) ?? const Hardware();
  return (
    Hardware(
        maker: joined.maker,
        speed: joined.speed,
        has: joined.has,
        lacks: joined.lacks,
        model: joined.model,
        prefer: of(wishes)),
    clash
  );
}

/// Whether the counted [processor] meets the musts of [ask], its speed judged
/// by the [place] of the pace tables (null where ci measured none).
bool meets(Hardware ask, Processor processor, String? place, Places places) {
  if (ask.maker.isNotEmpty && !ask.maker.contains(processor.maker)) {
    return false;
  }
  if (ask.model.isNotEmpty &&
      !ask.model.any((String m) => processor.name.contains(m) || processor.match.contains(m))) {
    return false;
  }
  // The flags of the processor: every level up to its own.
  final Set<String> flags = <String>{};
  if (processor.level != null) {
    for (final MapEntry<String, List<String>> e in places.levels.entries) {
      flags.addAll(e.value);
      flags.add(e.key);
      if (e.key == processor.level) {
        break;
      }
    }
  }
  if (!ask.has.every(flags.contains) || ask.lacks.any(flags.contains)) {
    return false;
  }
  if (ask.speed != null) {
    final Map<String, double>? parts = places.pace.places[place]?[processor.name];
    if (parts == null) {
      return false;
    }
    final double from = places.pace.slowFrom;
    return ask.speed == 'slow'
        ? parts.values.every((double v) => v >= from)
        : parts.values.every((double v) => v < from);
  }
  return true;
}

/// The share of the counted draws, in percent, that meets the musts of [ask].
double shareOf(Hardware ask, String? place, Places places) {
  int all = 0;
  int met = 0;
  for (final Processor p in places.processors.values) {
    all += p.share;
    if (meets(ask, p, place, places)) {
      met += p.share;
    }
  }
  return all == 0 ? 0 : 100 * met / all;
}

/// What a must met by [share] percent of draws costs over [draws] draws.
String _odds(double share, int draws) {
  final double miss = 1 - share / 100;
  if (draws <= 1) {
    return 'judged once, so red in ${(100 * miss).round()} % of runs';
  }
  double red = 1;
  double average = 0;
  for (int i = 0; i < draws; i++) {
    average += red;
    red *= miss;
  }
  return '${average.toStringAsFixed(1)} draws on average, red after $draws in ${(100 * red).toStringAsFixed(1)} % of runs';
}

/// What is wrong with the musts and wishes [ask] of one row, and what is worth
/// saying about them.
///
/// [label] is the row's runner label, [drawnHost] the label whose runners the row
/// draws from (the label itself, or the host of its machine), null when none;
/// [place] the place of the pace tables that measured it; [minutes] its limit
/// there; [walk] whether it is a walk.
(List<Problem>, List<String>) judgeHardware(
  String row,
  Hardware ask, {
  required String label,
  required String? drawnHost,
  required String? place,
  required int minutes,
  required bool walk,
  required int draws,
  required Places places,
}) {
  final List<Problem> problems = <Problem>[];
  final List<String> notes = <String>[];
  final List<String> drawn = <String>[
    for (final MapEntry<String, Label> e in places.labels.entries)
      if (e.value.drawn) e.key,
  ];
  if (drawnHost == null) {
    // A label whose processors are of another kind than every drawn one can
    // meet no ask of a maker, a flag or a model.
    final String? cpu = places.labels[label]?.cpu;
    final bool foreign = cpu != null && !drawn.any((String d) => places.labels[d]!.cpu == cpu);
    if (foreign && (ask.maker.isNotEmpty || ask.has.isNotEmpty || ask.model.isNotEmpty)) {
      problems.add(Problem('hardware-not-drawn',
          '$row: runs on $label, which is never drawn; only ${drawn.join(' and ')} are'));
    }
  }
  if (ask.speed != null && place == null) {
    problems.add(Problem('hardware-unmeasured',
        '$row: ci has measured no speed for rows on plain $label; fast and slow are measured in ${places.pace.places.keys.join(' and ')}'));
  }
  if (walk && drawnHost != null) {
    problems.add(Problem('hardware-walk', '$row: a walk runs in one job; a drawn row is a chain of jobs'));
  }
  if (!ask.noMust && drawnHost != null && (ask.speed == null || place != null)) {
    final double share = shareOf(ask, place, places);
    if (share < 100 * _rare) {
      final List<String> who = <String>[
        for (final Processor p in places.processors.values)
          if (meets(ask, p, place, places)) p.name,
      ];
      problems.add(Problem('hardware-rare',
          '$row: ${ask.phrase()} is ${share.round()} % of draws${who.isEmpty ? '' : ' (the ${who.join(', ')} alone)'}; ${_odds(share, draws)}'));
    } else if (share >= 100) {
      notes.add('$row: every processor ci has seen meets ${ask.phrase()}; the ask picks nothing');
    } else {
      notes.add('$row: ${ask.phrase()} is ${share.round()} % of draws; ${_odds(share, draws)}');
    }
  }
  final Hardware? wish = ask.prefer;
  if (wish != null) {
    if (drawnHost == null) {
      notes.add('$row: a wish is not judged on $label, whose processors ci has not counted');
    } else {
      if (draws > 0 && ask.noMust) {
        notes.add('$row: a wish (${wish.phrase()}) gets $draws draws, and then the row runs on what came');
      }
      if (minutes < _shortest) {
        problems.add(Problem('hardware-short',
            '$row: its limit is $minutes minutes; a draw given back waits in the queue again, 5 minutes in the median'));
      }
    }
  }
  return (problems, notes);
}
