import 'package:meta/meta.dart';

import '../model/campus.dart';
import '../model/settings/matching_settings.dart';
import 'match_text.dart';

/// Reads a CSV file of building acronyms and aliases and proposes what to
/// add to the buildings already set up. It never creates a building: rows
/// that match none are listed so the commander can add the building first.
///
/// ## The file
///
/// 1. Plain text (UTF-8), at most [maxLength] characters and [maxRows]
///    rows. Cells are separated by commas, tabs or semicolons; the
///    separator is detected. Quoted cells may hold separators and quotes
///    (RFC 4180). Blank lines and lines starting with `#` are skipped.
/// 2. An optional header row. Column names ignore case, spaces, `_` and
///    `-`:
///    - `ID` or `Building ID`: the building's ID.
///    - `Name` or `Building name`: its full name.
///    - `Building` or `Bldg`: its ID, acronym or full name.
///    - `Acronym`, `Code`, `Building code`, `Abbreviation` or `Short name`:
///      its acronym.
///    - `Alias`, `Aliases`, `AKA`, `Other names` or `Alternate names`,
///      optionally numbered (`Alias 2`): aliases. There may be several
///      alias columns.
///
///    Other columns are ignored and listed by name in the preview.
/// 3. Without a header, column 1 names the building (ID, acronym or full
///    name), column 2 is its acronym and every further column holds
///    aliases.
/// 4. One alias cell may hold several aliases separated by `;` or `|`
///    (only `|` when the file itself is separated by semicolons).
///
/// For example:
///
/// ```csv
/// Building,Acronym,Aliases
/// Science Hall,SCI,Science; SCNC
/// Alder Library,LIB,Library | Alder
/// ```
///
/// ## Matching rows to buildings
///
/// A row's ID, name and building cells are compared with each building's
/// ID, acronym and full name on [MatchText.key], so case, spaces and
/// punctuation do not matter. When a row has none of those cells, its
/// acronym names the building instead. A row whose cells name two
/// different buildings, or a spelling shared by two buildings, is a
/// problem and is skipped.
///
/// ## What is proposed
///
/// 1. The acronym is set when the building has none. When it has a
///    different one, the new acronym is added as an alias instead, with a
///    note.
/// 2. Each alias is added unless the building already has that spelling
///    (counted in [AliasCsvPreview.alreadyKnown]) or it already names
///    another building (a problem; it is skipped).
///
/// Messages quote single cells, shortened to [maxQuoted] characters; they
/// never repeat a whole row.
abstract final class BuildingAliasCsv {
  /// The longest file read, in characters.
  static const int maxLength = 1000000;

  /// The most rows read, not counting the header, blank lines and comments.
  static const int maxRows = 5000;

  /// The longest cell a row may hold.
  static const int maxCellLength = 500;

  /// The longest acronym or alias accepted.
  static const int maxAliasLength = 100;

  /// The longest cell text quoted in a message.
  static const int maxQuoted = 40;

  /// The most problems and notes listed; beyond that they are counted.
  static const int maxIssues = 200;

  /// Reads [text] and proposes changes to [buildings]. Entries of
  /// [aliasTable] count as spellings of their building, so an alias the
  /// table already gives to another building is a conflict.
  static AliasCsvPreview preview(
    String text, {
    required List<Building> buildings,
    Iterable<AliasEntry> aliasTable = const [],
  }) {
    if (text.length > maxLength) {
      return AliasCsvPreview.failed(
        'The file is too large. Use a file of at most '
        '${maxLength ~/ 1000} thousand characters.',
      );
    }
    var body = text;
    if (body.startsWith('\uFEFF')) body = body.substring(1);
    if (body.trim().isEmpty) {
      return AliasCsvPreview.failed('The file is empty.');
    }
    if (buildings.isEmpty) {
      return AliasCsvPreview.failed(
        'No buildings are set up yet. Add buildings in setup first.',
      );
    }
    final delimiter = _detectDelimiter(body, {
      for (final b in buildings) ...[
        MatchText.key(b.id),
        MatchText.key(b.name),
        if (b.acronym case final a?) MatchText.key(a),
      ],
    });
    final records = [
      for (final r in _readCsv(body, delimiter))
        if (!r.isBlank && !r.cells.first.trimLeft().startsWith('#')) r,
    ];
    if (records.isEmpty) {
      return AliasCsvPreview.failed('The file has no rows.');
    }
    final header = _Header.read(records.first.cells);
    final layout = header ?? _Header.positional(records);
    final rows = header == null ? records : records.sublist(1);
    if (!layout.hasIdentity) {
      return AliasCsvPreview.failed(
        'No column names the building. Add a header with a Building, ID, '
        'Name or Acronym column.',
      );
    }
    if (!layout.hasAdditions) {
      return AliasCsvPreview.failed(
        'No column holds acronyms or aliases. Add a header with an Acronym '
        'or Aliases column.',
      );
    }
    if (rows.isEmpty) {
      return AliasCsvPreview.failed('The file has a header but no rows.');
    }
    if (rows.length > maxRows) {
      return AliasCsvPreview.failed(
        'The file has ${rows.length} rows. Use a file of at most $maxRows '
        'rows.',
      );
    }
    final reader = _Reader(
      buildings: buildings,
      aliasTable: aliasTable,
      layout: layout,
      aliasSeparators: delimiter == ';' ? '|' : ';|',
    );
    for (final row in rows) {
      reader.readRow(row);
    }
    return reader.result(hasHeader: header != null);
  }

  /// [text] shortened to [maxQuoted] characters, in quotes.
  static String quote(String text) {
    final runes = text.runes.toList();
    final short = runes.length <= maxQuoted
        ? text
        : '${String.fromCharCodes(runes.take(maxQuoted - 1))}\u2026';
    return '"$short"';
  }
}

/// What one CSV column holds.
enum AliasCsvColumn {
  /// The building's ID.
  id,

  /// The building's full name.
  name,

  /// The building's ID, acronym or full name.
  building,

  /// The building's acronym.
  acronym,

  /// One or more aliases.
  alias,

  /// Nothing the import reads.
  ignored,
}

/// How serious an [AliasCsvIssue] is.
enum AliasCsvIssueKind {
  /// The row, or part of it, was skipped.
  problem,

  /// Something was imported differently than written, such as an acronym
  /// added as an alias.
  note,
}

/// A problem or note about one row of the file.
@immutable
final class AliasCsvIssue {
  /// Creates an issue.
  const AliasCsvIssue(this.line, this.message, this.kind);

  /// The 1-based file line the row starts on.
  final int line;

  /// What happened, quoting at most single cells.
  final String message;

  /// Whether the row was skipped or only noted.
  final AliasCsvIssueKind kind;

  @override
  bool operator ==(Object other) =>
      other is AliasCsvIssue &&
      other.line == line &&
      other.message == message &&
      other.kind == kind;

  @override
  int get hashCode => Object.hash(line, message, kind);

  @override
  String toString() => 'AliasCsvIssue($line, ${kind.name}: $message)';
}

/// A row that names no building that is set up.
@immutable
final class AliasCsvUnmatched {
  /// Creates the entry.
  const AliasCsvUnmatched(this.line, this.text);

  /// The 1-based file line the row starts on.
  final int line;

  /// The building cell as written, shortened to
  /// [BuildingAliasCsv.maxQuoted] characters.
  final String text;

  @override
  bool operator ==(Object other) =>
      other is AliasCsvUnmatched && other.line == line && other.text == text;

  @override
  int get hashCode => Object.hash(line, text);

  @override
  String toString() => 'AliasCsvUnmatched($line, $text)';
}

/// What the import adds to one building.
@immutable
final class AliasCsvChange {
  /// Creates a change.
  AliasCsvChange({
    required this.building,
    this.acronym,
    List<String> aliases = const [],
    List<int> lines = const [],
  }) : aliases = List.unmodifiable(aliases),
       lines = List.unmodifiable(lines);

  /// The building as it was when the file was read.
  final Building building;

  /// The acronym to set, when the building has none.
  final String? acronym;

  /// The aliases to add, in file order.
  final List<String> aliases;

  /// The file lines the additions come from.
  final List<int> lines;

  /// [current] with this change applied. Aliases it already has, and an
  /// acronym when it has gained one since, are not added twice; a
  /// different acronym it has gained since is kept, and the new one is
  /// added as an alias.
  Building applyTo(Building current) {
    final known = <String>{
      MatchText.key(current.id),
      MatchText.key(current.name),
      if (current.acronym case final a?) MatchText.key(a),
      for (final a in current.aliases) MatchText.key(a),
    };
    final hasAcronym = current.acronym?.trim().isNotEmpty ?? false;
    var newAcronym = current.acronym;
    final added = <String>[];
    if (acronym case final a?) {
      if (!hasAcronym) {
        newAcronym = a;
        known.add(MatchText.key(a));
      } else if (known.add(MatchText.key(a))) {
        added.add(a);
      }
    }
    for (final alias in aliases) {
      if (known.add(MatchText.key(alias))) added.add(alias);
    }
    if (newAcronym == current.acronym && added.isEmpty) return current;
    return current.copyWith(
      acronym: newAcronym,
      aliases: [...current.aliases, ...added],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AliasCsvChange &&
      other.building == building &&
      other.acronym == acronym &&
      _listEquals(other.aliases, aliases) &&
      _listEquals(other.lines, lines);

  @override
  int get hashCode => Object.hash(
    building,
    acronym,
    Object.hashAll(aliases),
    Object.hashAll(lines),
  );

  @override
  String toString() =>
      'AliasCsvChange(${building.id}, acronym: $acronym, aliases: $aliases)';
}

/// The result of reading an alias CSV: what would change, what matched
/// nothing and what went wrong. Nothing is changed until [applyTo] runs.
@immutable
final class AliasCsvPreview {
  /// Creates a preview.
  AliasCsvPreview({
    List<AliasCsvChange> changes = const [],
    List<AliasCsvUnmatched> unmatched = const [],
    List<AliasCsvIssue> issues = const [],
    List<String> ignoredColumns = const [],
    this.rowCount = 0,
    this.alreadyKnown = 0,
    this.moreIssues = 0,
    this.moreProblems = 0,
    this.hasHeader = false,
    this.error,
  }) : changes = List.unmodifiable(changes),
       unmatched = List.unmodifiable(unmatched),
       issues = List.unmodifiable(issues),
       ignoredColumns = List.unmodifiable(ignoredColumns);

  /// A preview for a file that could not be read at all.
  factory AliasCsvPreview.failed(String error) => AliasCsvPreview(error: error);

  /// Why the whole file could not be read, or `null`.
  final String? error;

  /// What would be added, one entry per building, in building order.
  final List<AliasCsvChange> changes;

  /// Rows that name no building that is set up.
  final List<AliasCsvUnmatched> unmatched;

  /// Problems and notes, by line, at most [BuildingAliasCsv.maxIssues].
  final List<AliasCsvIssue> issues;

  /// Problems and notes beyond those in [issues].
  final int moreIssues;

  /// The problems among [moreIssues]; the rest are notes.
  final int moreProblems;

  /// Header names of columns that were not read, shortened.
  final List<String> ignoredColumns;

  /// Rows read, not counting the header, blank lines and comments.
  final int rowCount;

  /// Acronyms and aliases skipped because the building already has them.
  final int alreadyKnown;

  /// Whether the first row was read as a header.
  final bool hasHeader;

  /// Acronyms that would be set.
  int get acronymCount => changes.where((c) => c.acronym != null).length;

  /// Aliases that would be added.
  int get aliasCount => changes.fold(0, (n, c) => n + c.aliases.length);

  /// Rows, or parts of rows, that were skipped as problems.
  int get problemCount =>
      issues.where((i) => i.kind == AliasCsvIssueKind.problem).length;

  /// Whether applying would change anything.
  bool get canApply => error == null && changes.isNotEmpty;

  /// [buildings] with every change applied, matched by ID. Buildings
  /// removed since the file was read are skipped; none are created.
  List<Building> applyTo(List<Building> buildings) {
    final byId = {for (final c in changes) c.building.id: c};
    return [for (final b in buildings) byId[b.id]?.applyTo(b) ?? b];
  }

  /// One plain sentence or two about the result, such as
  /// `Adds 3 aliases and 1 acronym to 2 buildings. 1 row matches no
  /// building.`
  String get summary {
    if (error case final e?) return e;
    final parts = <String>[];
    if (changes.isEmpty) {
      parts.add('Nothing to add.');
    } else {
      final what = [
        if (aliasCount > 0) _count(aliasCount, 'alias', 'aliases'),
        if (acronymCount > 0) _count(acronymCount, 'acronym', 'acronyms'),
      ].join(' and ');
      parts.add(
        'Adds $what to ${_count(changes.length, 'building', 'buildings')}.',
      );
    }
    if (unmatched.isNotEmpty) {
      parts.add(
        unmatched.length == 1
            ? '1 row matches no building.'
            : '${unmatched.length} rows match no building.',
      );
    }
    final problems = problemCount + moreProblems;
    if (problems > 0) {
      parts.add('${_count(problems, 'problem', 'problems')} skipped.');
    }
    if (alreadyKnown > 0) {
      parts.add(
        alreadyKnown == 1
            ? '1 spelling is already known.'
            : '$alreadyKnown spellings are already known.',
      );
    }
    return parts.join(' ');
  }

  static String _count(int n, String one, String many) =>
      '$n ${n == 1 ? one : many}';

  @override
  String toString() =>
      'AliasCsvPreview(${error ?? '${changes.length} changes, '
              '${unmatched.length} unmatched, ${issues.length} issues'})';
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

// ------------------------------------------------------------------ header

final class _Header {
  _Header(this.columns, this.names);

  /// What each column holds.
  final List<AliasCsvColumn> columns;

  /// The header text of each column, or empty without a header.
  final List<String> names;

  static const _ids = {'id', 'buildingid', 'bldgid'};
  static const _names = {'name', 'buildingname', 'bldgname', 'fullname'};
  static const _buildings = {'building', 'bldg'};
  static const _acronyms = {
    'acronym',
    'buildingacronym',
    'code',
    'buildingcode',
    'bldgcode',
    'abbreviation',
    'abbr',
    'abbrev',
    'shortcode',
    'shortname',
  };
  static final RegExp _aliasNames = RegExp(
    r'^(alias(es)?|aka|alsoknownas|othernames?|alternatenames?|altnames?)'
    r'[0-9]*$',
  );

  static AliasCsvColumn _role(String cell) {
    final key = cell.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
    if (_ids.contains(key)) return AliasCsvColumn.id;
    if (_names.contains(key)) return AliasCsvColumn.name;
    if (_buildings.contains(key)) return AliasCsvColumn.building;
    if (_acronyms.contains(key)) return AliasCsvColumn.acronym;
    if (_aliasNames.hasMatch(key)) return AliasCsvColumn.alias;
    return AliasCsvColumn.ignored;
  }

  /// The header in [cells], or `null` when no cell is a known column name.
  static _Header? read(List<String> cells) {
    final roles = [for (final c in cells) _role(c)];
    if (roles.every((r) => r == AliasCsvColumn.ignored)) return null;
    // Only the first ID, name, building and acronym columns are read.
    final seen = <AliasCsvColumn>{};
    for (var i = 0; i < roles.length; i++) {
      final r = roles[i];
      if (r == AliasCsvColumn.alias || r == AliasCsvColumn.ignored) continue;
      if (!seen.add(r)) roles[i] = AliasCsvColumn.ignored;
    }
    return _Header(roles, [for (final c in cells) c.trim()]);
  }

  /// Columns by position: building, acronym, then aliases.
  static _Header positional(List<_Record> records) {
    final width = records.fold(
      0,
      (w, r) => r.cells.length > w ? r.cells.length : w,
    );
    return _Header([
      for (var i = 0; i < width; i++)
        switch (i) {
          0 => AliasCsvColumn.building,
          1 => AliasCsvColumn.acronym,
          _ => AliasCsvColumn.alias,
        },
    ], const []);
  }

  bool get hasIdentity => columns.any(
    (c) =>
        c == AliasCsvColumn.id ||
        c == AliasCsvColumn.name ||
        c == AliasCsvColumn.building ||
        c == AliasCsvColumn.acronym,
  );

  bool get hasAdditions => columns.any(
    (c) => c == AliasCsvColumn.acronym || c == AliasCsvColumn.alias,
  );

  int indexOf(AliasCsvColumn role) => columns.indexOf(role);

  List<String> get ignoredNames => [
    for (var i = 0; i < columns.length && i < names.length; i++)
      if (columns[i] == AliasCsvColumn.ignored && names[i].isNotEmpty)
        _shorten(names[i]),
  ];
}

String _shorten(String text) {
  final runes = text.runes.toList();
  if (runes.length <= BuildingAliasCsv.maxQuoted) return text;
  return '${String.fromCharCodes(runes.take(BuildingAliasCsv.maxQuoted - 1))}'
      '\u2026';
}

// ------------------------------------------------------------------ reader

final class _Draft {
  _Draft(this.building);

  final Building building;
  String? acronym;
  final List<String> aliases = [];
  final Set<int> lines = {};
}

final class _Reader {
  _Reader({
    required List<Building> buildings,
    required Iterable<AliasEntry> aliasTable,
    required this.layout,
    required String aliasSeparators,
  }) : _buildings = buildings,
       _aliasSplit = RegExp('[${RegExp.escape(aliasSeparators)}]') {
    for (final b in buildings) {
      if (_byId.containsKey(b.id)) continue;
      _byId[b.id] = b;
      _addSpelling(b.id, b.id);
      _addSpelling(b.name, b.id);
      if (b.acronym case final a?) _addSpelling(a, b.id);
      for (final a in b.aliases) {
        _addSpelling(a, b.id);
      }
      _identity(b.id, b.id);
      _identity(b.name, b.id);
      if (b.acronym case final a?) _identity(a, b.id);
    }
    for (final entry in aliasTable) {
      if (_byId.containsKey(entry.buildingId)) {
        _addSpelling(entry.alias, entry.buildingId);
      }
    }
  }

  final List<Building> _buildings;
  final _Header layout;
  final RegExp _aliasSplit;

  final Map<String, Building> _byId = {};

  /// Every known spelling (ID, name, acronym, alias, alias table and
  /// what this import adds), by comparison key, to building IDs.
  final Map<String, Set<String>> _spellings = {};

  /// IDs, names and acronyms by comparison key, to building IDs: what a
  /// row may name a building by.
  final Map<String, Set<String>> _identities = {};

  final Map<String, _Draft> _drafts = {};
  final List<AliasCsvUnmatched> _unmatched = [];
  final List<AliasCsvIssue> _issues = [];
  int _moreIssues = 0;
  int _moreProblems = 0;
  int _rows = 0;
  int _alreadyKnown = 0;

  static final RegExp _space = RegExp(r'\s+');

  void _addSpelling(String text, String buildingId) {
    final key = MatchText.key(text);
    if (key.isEmpty) return;
    _spellings.putIfAbsent(key, () => {}).add(buildingId);
  }

  void _identity(String text, String buildingId) {
    final key = MatchText.key(text);
    if (key.isEmpty) return;
    _identities.putIfAbsent(key, () => {}).add(buildingId);
  }

  void _issue(int line, String message, AliasCsvIssueKind kind) {
    if (_issues.length >= BuildingAliasCsv.maxIssues) {
      _moreIssues++;
      if (kind == AliasCsvIssueKind.problem) _moreProblems++;
      return;
    }
    _issues.add(AliasCsvIssue(line, message, kind));
  }

  void _problem(int line, String message) =>
      _issue(line, message, AliasCsvIssueKind.problem);

  String _cell(_Record row, AliasCsvColumn role) {
    final i = layout.indexOf(role);
    if (i < 0 || i >= row.cells.length) return '';
    return _tidy(row.cells[i]);
  }

  static String _tidy(String text) => text.replaceAll(_space, ' ').trim();

  void readRow(_Record row) {
    _rows++;
    final line = row.line;
    if (row.cells.any((c) => c.length > BuildingAliasCsv.maxCellLength)) {
      _problem(
        line,
        'A cell is longer than ${BuildingAliasCsv.maxCellLength} '
        'characters; the row was skipped.',
      );
      return;
    }
    final id = _cell(row, AliasCsvColumn.id);
    final name = _cell(row, AliasCsvColumn.name);
    final any = _cell(row, AliasCsvColumn.building);
    final acronym = _cell(row, AliasCsvColumn.acronym);
    final aliases = <String>[
      for (var i = 0; i < layout.columns.length && i < row.cells.length; i++)
        if (layout.columns[i] == AliasCsvColumn.alias)
          for (final part in row.cells[i].split(_aliasSplit))
            if (_tidy(part).isNotEmpty) _tidy(part),
    ];

    // Which building the row names.
    final named = <(String, Set<String>)>[
      if (id.isNotEmpty) (id, _findId(id)),
      if (name.isNotEmpty) (name, _find(name, byName: true)),
      if (any.isNotEmpty) (any, _find(any)),
    ];
    var usesAcronym = false;
    if (named.isEmpty && acronym.isNotEmpty) {
      named.add((acronym, _find(acronym)));
      usesAcronym = true;
    }
    if (named.isEmpty) {
      _problem(line, 'The row names no building; it was skipped.');
      return;
    }
    if (acronym.isEmpty && aliases.isEmpty) {
      _problem(line, 'The row has no acronym or alias to add.');
      return;
    }
    for (final (text, ids) in named) {
      if (ids.length > 1) {
        _problem(
          line,
          '${BuildingAliasCsv.quote(text)} matches more than one building '
          '(${_names(ids)}); the row was skipped.',
        );
        return;
      }
    }
    final found = {for (final (_, ids) in named) ...ids};
    if (found.isEmpty) {
      _unmatched.add(AliasCsvUnmatched(line, _shorten(named.first.$1)));
      return;
    }
    if (found.length > 1 || named.any((n) => n.$2.isEmpty)) {
      final missing = named.where((n) => n.$2.isEmpty).map((n) => n.$1);
      _problem(
        line,
        found.length > 1
            ? 'The building cells name different buildings '
                  '(${_names(found)}); the row was skipped.'
            : '${BuildingAliasCsv.quote(missing.first)} does not name '
                  '${_byId[found.single]!.name}; the row was skipped.',
      );
      return;
    }
    final building = _byId[found.single]!;
    final draft = _drafts.putIfAbsent(building.id, () => _Draft(building));

    if (acronym.isNotEmpty && !usesAcronym) {
      _addAcronym(line, draft, acronym);
    }
    for (final alias in aliases) {
      _addAlias(line, draft, alias);
    }
  }

  Set<String> _findId(String text) {
    if (_byId.containsKey(text)) return {text};
    final key = MatchText.key(text);
    return {
      for (final b in _byId.values)
        if (MatchText.key(b.id) == key) b.id,
    };
  }

  Set<String> _find(String text, {bool byName = false}) {
    final key = MatchText.key(text);
    if (key.isEmpty) return const {};
    if (byName) {
      return {
        for (final b in _byId.values)
          if (MatchText.key(b.name) == key) b.id,
      };
    }
    return {...?_identities[key]};
  }

  String _names(Iterable<String> ids) =>
      [for (final id in ids) _byId[id]?.name ?? id].join(', ');

  /// Whether [text] can be added to [draft]: not too long, has letters or
  /// digits, not already a spelling of this or another building.
  bool _check(int line, _Draft draft, String text, String what) {
    if (!_valid(line, draft, text, what)) return false;
    if (_spellings[MatchText.key(text)]?.contains(draft.building.id) ?? false) {
      _alreadyKnown++;
      draft.lines.add(line);
      return false;
    }
    return true;
  }

  /// Whether [text] is short enough, has letters or digits, and names no
  /// other building.
  bool _valid(int line, _Draft draft, String text, String what) {
    if (text.runes.length > BuildingAliasCsv.maxAliasLength) {
      _problem(
        line,
        'The $what ${BuildingAliasCsv.quote(text)} is longer than '
        '${BuildingAliasCsv.maxAliasLength} characters; it was skipped.',
      );
      return false;
    }
    final key = MatchText.key(text);
    if (key.isEmpty) {
      _problem(
        line,
        'The $what ${BuildingAliasCsv.quote(text)} has no letters A to Z '
        'or digits, which room matching compares; it was skipped.',
      );
      return false;
    }
    final owners = _spellings[key] ?? const {};
    final others = owners.where((id) => id != draft.building.id).toSet();
    if (others.isNotEmpty) {
      _problem(
        line,
        '${BuildingAliasCsv.quote(text)} already names ${_names(others)}; '
        'it was not added to ${draft.building.name}.',
      );
      return false;
    }
    return true;
  }

  /// Sets the acronym of a building that has none, even when it is
  /// already its ID or an alias; otherwise adds a different acronym as an
  /// alias, with a note.
  void _addAcronym(int line, _Draft draft, String acronym) {
    final current = draft.building.acronym?.trim() ?? '';
    final kept = current.isNotEmpty ? current : draft.acronym;
    if (kept == null) {
      if (!_valid(line, draft, acronym, 'acronym')) return;
      _addSpelling(acronym, draft.building.id);
      draft.lines.add(line);
      draft.acronym = acronym;
      return;
    }
    if (MatchText.key(kept) == MatchText.key(acronym)) {
      _alreadyKnown++;
      draft.lines.add(line);
      return;
    }
    if (!_check(line, draft, acronym, 'acronym')) return;
    _addSpelling(acronym, draft.building.id);
    draft.lines.add(line);
    draft.aliases.add(acronym);
    _issue(
      line,
      '${draft.building.name} already has the acronym '
      '${BuildingAliasCsv.quote(kept)}; '
      '${BuildingAliasCsv.quote(acronym)} is added as an alias.',
      AliasCsvIssueKind.note,
    );
  }

  void _addAlias(int line, _Draft draft, String alias) {
    if (!_check(line, draft, alias, 'alias')) return;
    _addSpelling(alias, draft.building.id);
    draft.lines.add(line);
    draft.aliases.add(alias);
  }

  AliasCsvPreview result({required bool hasHeader}) {
    final changes = [
      for (final b in _buildings)
        if (_drafts[b.id] case final d?
            when d.acronym != null || d.aliases.isNotEmpty)
          AliasCsvChange(
            building: d.building,
            acronym: d.acronym,
            aliases: d.aliases,
            lines: d.lines.toList()..sort(),
          ),
    ];
    return AliasCsvPreview(
      changes: changes,
      unmatched: _unmatched,
      issues: _issues,
      moreIssues: _moreIssues,
      moreProblems: _moreProblems,
      ignoredColumns: layout.ignoredNames,
      rowCount: _rows,
      alreadyKnown: _alreadyKnown,
      hasHeader: hasHeader,
    );
  }
}

// --------------------------------------------------------------------- CSV

/// One CSV record and the 1-based line it starts on.
final class _Record {
  _Record(this.line, this.cells);

  final int line;
  final List<String> cells;

  bool get isBlank => cells.every((c) => c.trim().isEmpty);
}

const List<String> _delimiters = [',', '\t', ';'];

/// The separator of [text]: the one whose first row has the most known
/// column names; without a header, the one whose first cells name the
/// most buildings in [identities] (comparison keys of IDs, names and
/// acronyms), so `sci,SCI,A;B;C` is read as commas with three aliases;
/// else the one that splits the first rows into the most columns most
/// consistently; else a comma.
String _detectDelimiter(String text, Set<String> identities) {
  var best = ',';
  var bestNamed = 0;
  var bestHits = 0;
  var bestScore = 0.0;
  for (final d in _delimiters) {
    final rows = [
      for (final r in _readCsv(text, d, maxRecords: 8))
        if (!r.isBlank && !r.cells.first.trimLeft().startsWith('#')) r,
    ];
    if (rows.isEmpty) continue;
    final named =
        _Header.read(rows.first.cells)?.columns
            .where((c) => c != AliasCsvColumn.ignored)
            .length ??
        0;
    final widths = [for (final r in rows) r.cells.length];
    final widest = widths.reduce((a, b) => a > b ? a : b);
    final score = widest < 2
        ? 0.0
        : widest * widths.where((w) => w == widest).length / widths.length;
    final hits = named > 0 || widest < 2
        ? 0
        : rows
              .where((r) => identities.contains(MatchText.key(r.cells.first)))
              .length;
    final better =
        named > bestNamed ||
        (named == bestNamed &&
            (hits > bestHits || (hits == bestHits && score > bestScore)));
    if (better) {
      best = d;
      bestNamed = named;
      bestHits = hits;
      bestScore = score;
    }
  }
  return best;
}

/// Reads [text] as CSV (RFC 4180). Lines may end in CRLF, LF or CR.
List<_Record> _readCsv(String text, String delimiter, {int? maxRecords}) {
  final records = <_Record>[];
  var cells = <String>[];
  final cell = StringBuffer();
  var line = 1;
  var recordLine = 1;
  var inQuotes = false;
  var i = 0;

  void endRecord() {
    cells.add(cell.toString());
    cell.clear();
    records.add(_Record(recordLine, cells));
    cells = <String>[];
  }

  while (i < text.length) {
    if (maxRecords != null && records.length >= maxRecords) return records;
    final c = text[i];
    if (inQuotes) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i += 2;
          continue;
        }
        inQuotes = false;
        i++;
        continue;
      }
      if (c == '\r' || c == '\n') {
        if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
        cell.write(' ');
        line++;
        i++;
        continue;
      }
      cell.write(c);
      i++;
      continue;
    }
    if (c == '"' && cell.toString().trim().isEmpty) {
      cell.clear();
      inQuotes = true;
      i++;
      continue;
    }
    if (c == delimiter) {
      cells.add(cell.toString());
      cell.clear();
      i++;
      continue;
    }
    if (c == '\r' || c == '\n') {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      endRecord();
      line++;
      recordLine = line;
      i++;
      continue;
    }
    cell.write(c);
    i++;
  }
  if (cell.isNotEmpty || cells.isNotEmpty) endRecord();
  return records;
}
