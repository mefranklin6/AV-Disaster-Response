/// Room and building matching: turns room names, hostnames and schedule
/// locations into building and room IDs through the configurable pattern and
/// alias pipeline, with a confidence for the review queue.
///
/// It holds the following:
/// 1. `MatchText` and `RoomNumbers`: normalization shared by every step.
/// 2. `BuildingResolver`: building codes and names to buildings.
/// 3. `RoomMatcher`: the pipeline for one piece of text.
/// 4. `CampusMatcher`: assigns devices and schedule entries, with review
///    items and `RoomProposals`.
/// 5. `PatternTester`: the settings screen's live pattern tester.
/// 6. `BuildingAliasCsv`: reads a CSV of building acronyms and aliases
///    and previews what it adds to the buildings set up.
library;

export 'alias_csv.dart';
export 'building_resolver.dart';
export 'campus_matcher.dart';
export 'match_result.dart';
export 'match_text.dart';
export 'pattern_tester.dart';
export 'room_matcher.dart';
export 'room_proposals.dart';
