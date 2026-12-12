// avoid_print cases. 'ok ...' must not be flagged, 'bad ...' must -- on the
// print's line. A print guarded by kDebugMode never runs in a release build,
// which is why Dart's own avoid_print lint skips it too.
import 'package:flutter/foundation.dart';
import 'package:flutter/foundation.dart' as foundation;

void plain() {
  print('loaded'); // 'bad unguarded'
}

void guardedOneLine(Object e) {
  if (kDebugMode) print('error: $e'); // 'ok kDebugMode one-liner'
}

void guardedBlock(Object e) {
  if (kDebugMode) {
    print('error: $e'); // 'ok kDebugMode block'
  }
}

void guardedAnd(bool verbose) {
  if (kDebugMode && verbose) {
    print('verbose'); // 'ok kDebugMode && other'
  }
}

void guardedPrefixed() {
  if (foundation.kDebugMode) {
    print('prefixed'); // 'ok prefixed kDebugMode'
  }
}

void elseBranch() {
  if (kDebugMode) {
    debugPrint('debug');
  } else {
    print('release'); // 'bad else branch runs in release'
  }
}

void negated() {
  if (!kDebugMode) {
    print('release only'); // 'bad negated guard'
  }
}

void orGuard(bool force) {
  if (kDebugMode || force) {
    print('maybe release'); // 'bad || can run in release'
  }
}

void closureInGuard() {
  if (kDebugMode) {
    Future<void>.delayed(Duration.zero, () {
      print('later'); // 'ok closure inside guard'
    });
  }
}
