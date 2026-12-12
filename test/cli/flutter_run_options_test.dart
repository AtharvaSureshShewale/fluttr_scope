import 'dart:io';

import 'package:args/args.dart';
import 'package:fluttr_scope/src/cli/flutter_run_options.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory project;

  setUp(() async {
    project = await Directory.systemTemp.createTemp('fluttr_scope_run_args');
    await Directory(p.join(project.path, 'env')).create();
    await File(p.join(project.path, 'env', 'staging.json')).writeAsString('{}');
  });

  tearDown(() => project.delete(recursive: true));

  List<String> runArgs(List<String> args) {
    final parser = ArgParser();
    addFlutterRunOptions(parser);
    return flutterRunArgs(parser.parse(args), project.path);
  }

  test('nothing given, nothing passed', () {
    expect(runArgs([]), isEmpty);
  });

  test('--dart-define is passed as given, commas included', () {
    expect(
      runArgs(['--dart-define=A=1', '--dart-define', 'LIST=a,b']),
      ['--dart-define=A=1', '--dart-define=LIST=a,b'],
    );
  });

  test('a define file relative to the project folder is made absolute', () {
    // flutter run runs in the project folder, so the path must not depend
    // on where fluttr_scope was started.
    expect(runArgs(['--dart-define-from-file=env/staging.json']), [
      '--dart-define-from-file=${p.normalize(p.join(p.absolute(project.path), 'env', 'staging.json'))}',
    ]);
  });

  test('an absolute define file path is kept', () {
    final file = p.join(project.path, 'env', 'staging.json');
    expect(runArgs(['--dart-define-from-file', file]), ['--dart-define-from-file=${p.absolute(file)}']);
  });

  test('a missing define file is an error, not a launch without config', () {
    expect(
      () => runArgs(['--dart-define-from-file=env/prod_typo.json']),
      throwsA(isA<FormatException>()),
    );
  });
}
