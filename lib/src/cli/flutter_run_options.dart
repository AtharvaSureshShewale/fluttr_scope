import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;

/// Adds `--dart-define` and `--dart-define-from-file`, passed on to every
/// `flutter run` that `measure` and `prioritize` start. Apps that read their
/// config with `String.fromEnvironment` (backend URLs, API endpoints,
/// staging vs production) need them to launch the way the team runs them.
void addFlutterRunOptions(ArgParser parser) {
  parser
    ..addMultiOption(
      'dart-define',
      valueHelp: 'KEY=VALUE',
      splitCommas: false,
      help: 'Passed to flutter run. Repeat for more than one.',
    )
    ..addMultiOption(
      'dart-define-from-file',
      valueHelp: 'path',
      splitCommas: false,
      help: 'Passed to flutter run, e.g. env/staging.json. Repeat for more than one.',
    );
}

/// The extra `flutter run` arguments from [addFlutterRunOptions]'s options.
///
/// `flutter run` runs in the project folder, so a file path is made absolute
/// first: relative to the current folder if it exists there, otherwise
/// relative to [projectDir]. A file that exists in neither is an error,
/// because a launch without its config could silently talk to the wrong
/// backend.
List<String> flutterRunArgs(ArgResults args, String projectDir) {
  return [
    for (final define in args['dart-define'] as List<String>) '--dart-define=$define',
    for (final file in args['dart-define-from-file'] as List<String>)
      '--dart-define-from-file=${_resolveDefineFile(file, projectDir)}',
  ];
}

String _resolveDefineFile(String file, String projectDir) {
  for (final candidate in [
    p.absolute(file),
    p.normalize(p.join(p.absolute(projectDir), file)),
  ]) {
    if (File(candidate).existsSync()) return candidate;
  }
  throw FormatException(
    '--dart-define-from-file: "$file" not found (looked in the current folder and in $projectDir).',
  );
}
