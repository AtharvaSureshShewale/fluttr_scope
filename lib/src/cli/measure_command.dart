import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../model/category.dart';
import '../runtime/developer_findings.dart';
import '../runtime/environment_metadata.dart';
import '../runtime/device_detection.dart';
import '../runtime/frame_budget.dart';
import '../runtime/measurement_result.dart';
import '../runtime/multi_run.dart';
import '../runtime/rebuild_frame_correlation.dart';
import '../runtime/runtime_driver.dart';
import '../runtime/unified_finding.dart';
import '../runtime/variance_diagnosis.dart';
import '../static/all_rules.dart';
import '../static/engine.dart';
import 'capture_seconds.dart';
import 'flutter_run_options.dart';
import 'format_bytes.dart';
import 'load_config.dart';

class MeasureCommand extends Command<int> {
  @override
  final name = 'measure';

  @override
  final description =
      'Launch a Flutter app in debug mode and measure widget rebuild counts '
      'by creation location, per-frame build/raster timing, and '
      'retained-heap growth.';

  MeasureCommand() {
    addSecondsOption(argParser, fixedDefault: 10);
    argParser
      ..addOption(
        'device',
        help: 'flutter run -d <device>. If omitted, the only connected device '
            'is used; with several connected, you must pick one.',
      )
      ..addOption(
        'format',
        allowed: ['console', 'json'],
        defaultsTo: 'console',
        help: 'Output format.',
      )
      ..addOption('out', help: 'Write the report to this file instead of stdout.')
      ..addOption(
        'flow',
        help: 'An integration_test file that drives the app during each run '
            '(e.g. integration_test/flow_test.dart), so every run does the same '
            'thing. Recording starts when the flow is ready and stops when it '
            'finishes; --seconds becomes the time limit (default 300s). See README.',
      )
      ..addOption(
        'runs',
        defaultsTo: '5',
        help: 'Number of complete measurement runs (each a full app '
            'launch/relaunch) to average across for a statistically '
            'trustworthy result. --runs=1 reproduces the original single-run '
            'report exactly (no statistics section).',
      )
      ..addOption(
        'warmup',
        defaultsTo: '0',
        help: 'Seconds of frame data (from the start of the capture) to report '
            'separately as STARTUP, excluded from the steady-state frame-budget '
            'stats -- e.g. heavy first-frame asset loading otherwise blends '
            'into and inflates the steady-state numbers. 0 (default) reports '
            'a single unsplit block, matching prior behavior. Does not affect '
            'the rebuild-count list, only the frame-budget report.',
      )
      ..addFlag(
        'verbose',
        help: 'Stream flutter run\'s own output while launching (useful while '
            'a build is slow, e.g. the first Gradle/CMake run).',
      )
      ..addFlag(
        'profile',
        negatable: false,
        help: 'Build in profile mode for frame timings close to what users see. '
            'Needs a physical device (emulators cannot run profile builds). Rebuild '
            'counts and line coverage only exist in debug builds, so they are left '
            'out: measure those in debug mode.',
      )
      ..addFlag(
        'technical',
        help: 'Show the raw technical rebuild-to-frame report (rule ids, exact '
            'stats, no plain-language framing) instead of the default '
            'developer-friendly findings report. Console format only -- '
            '--format=json is unaffected either way and always includes the '
            'full raw data.',
      );
    addFlutterRunOptions(argParser);
  }

  @override
  Future<int> run() async {
    final targetArg = argResults!.rest.isEmpty ? '.' : argResults!.rest.first;
    final seconds = captureSeconds(argResults!, fixedDefault: 10);
    final List<String> extraRunArgs;
    try {
      extraRunArgs = flutterRunArgs(argResults!, targetArg);
    } on FormatException catch (e) {
      stderr.writeln(e.message);
      return 64;
    }
    final String device;
    try {
      device = (argResults!['device'] as String?) ?? await detectDevice();
    } on StateError catch (e) {
      stderr.writeln(e.message);
      return 2;
    }
    final verbose = argResults!['verbose'] as bool;
    final warmup = Duration(seconds: int.parse(argResults!['warmup'] as String));
    final runs = int.parse(argResults!['runs'] as String);
    final onLaunchOutput = verbose ? (String line) => stderr.writeln('  $line') : null;

    final flow = argResults!['flow'] as String?;
    final profile = argResults!['profile'] as bool;
    final mode = profile ? 'profile mode' : 'debug mode';
    if (profile && detectEnvironment(device: device).looksLikeEmulator) {
      stderr.writeln('--profile needs a physical device: emulators cannot run profile builds.');
      return 64;
    }
    if (runs <= 1) {
      // Unchanged from before --runs existed: exactly the original
      // single-run path, reachable via --runs=1.
      stderr.writeln(
        'Launching on $device ($mode) and capturing ${profile ? 'frames' : 'rebuilds'} '
        '${flow == null ? 'for ${seconds}s' : 'until the flow finishes (at most ${seconds}s)'}...',
      );

      final MeasurementResult result;
      try {
        result = await RuntimeDriver().measure(
          targetArg,
          duration: Duration(seconds: seconds),
          device: device,
          onLaunchOutput: onLaunchOutput,
          flow: flow,
          profile: profile,
          extraRunArgs: extraRunArgs,
        );
      } on AppLaunchException catch (e) {
        stderr.writeln(e.describe());
        return 1;
      }
      if (result.flowCompleted == false) {
        stderr.writeln('Warning: ${flowTimeoutReason(Duration(seconds: seconds))}.');
      }
      result.rebuilds.sort((a, b) => b.rebuildCount.compareTo(a.rebuildCount));
      result.frames.sort((a, b) => a.frameNumber.compareTo(b.frameNumber));

      final output = switch (argResults!['format']) {
        'json' => _toJsonReport(result),
        _ => _toConsoleReport(result, warmup),
      };
      await _write(output);
      return 0;
    }

    stderr.writeln(
      'Running $runs measurement runs on $device ($mode), '
      '${flow == null ? '${seconds}s each' : 'each driven by $flow (at most ${seconds}s)'}, '
      '${warmup.inSeconds}s warm-up...',
    );
    final summary = await measureMultipleRuns(
      targetPath: targetArg,
      runs: runs,
      duration: Duration(seconds: seconds),
      warmup: warmup,
      device: device,
      onLaunchOutput: onLaunchOutput,
      onRunStart: (i, total) => stderr.writeln('Run $i/$total...'),
      flow: flow,
      profile: profile,
      extraRunArgs: extraRunArgs,
    );

    final diagnosis = diagnoseVariance(summary);
    final technical = argResults!['technical'] as bool;

    RebuildFrameCorrelationResult? correlation;
    List<WidgetFrameImpactSummary>? widgetImpacts;
    // Joining findings to rebuilds needs rebuild data, which profile builds lack.
    if (summary.validRuns.isNotEmpty && !profile) {
      final staticFindings =
          await AnalysisEngine(allRules(), config: loadProjectConfig(targetArg))
              .analyze(targetArg);
      final performanceFindings =
          staticFindings.where((f) => f.category == Category.performance).toList();
      widgetImpacts = aggregateWidgetFrameImpactsAcrossRuns(
        [for (final r in summary.validRuns) r.widgetFrameImpacts],
      );
      correlation = correlateRebuildsToFrames(performanceFindings, widgetImpacts);
    }

    final output = switch (argResults!['format']) {
      // JSON is unaffected by --technical: it's always the full raw data,
      // which is what a machine-readable consumer wants regardless of how
      // the console happens to render it for a human.
      'json' => const JsonEncoder.withIndent('  ').convert({
          ...summary.toJson(),
          if (diagnosis != null) 'varianceDiagnosis': diagnosis.toJson(),
          if (correlation != null)
            'rebuildFrameCorrelation': {
              'matched': [
                for (final m in correlation.matched)
                  {'finding': m.finding.toJson(), 'impact': m.impact.toJson()},
              ],
              'runtimeOnly': [for (final r in correlation.runtimeOnly) r.impact.toJson()],
              'notExercised': [
                for (final n in correlation.notExercised) n.finding.toJson(),
              ],
            },
        }),
      _ => [
          formatMultiRunReport(summary),
          if (diagnosis != null) formatVarianceDiagnosis(diagnosis),
          if (correlation != null)
            technical
                ? formatRebuildFrameCorrelation(correlation)
                : formatDeveloperFindingsReport(buildUnifiedFindings(
                    widgetImpacts!,
                    correlation,
                    totalRuns: summary.validRuns.length,
                    warmup: warmup,
                    steadyStateDuration: Duration(seconds: seconds),
                    overallConfidence: summary.overBudgetPercent!.confidence,
                    flow: summary.flow,
                  )),
        ].join('\n'),
    };
    await _write(output);
    return summary.validRuns.isEmpty ? 1 : 0;
  }

  Future<void> _write(String output) async {
    final outPath = argResults!['out'] as String?;
    if (outPath != null) {
      await File(outPath).writeAsString(output);
    } else {
      stdout.writeln(output);
    }
  }
}

String _toJsonReport(MeasurementResult result) {
  const encoder = JsonEncoder.withIndent('  ');
  return encoder.convert(result.toJson());
}

String _toConsoleReport(MeasurementResult result, Duration warmup) {
  final buffer = StringBuffer();

  if (result.rebuilds.isEmpty) {
    buffer.writeln('No rebuilds captured.');
  } else {
    for (final record in result.rebuilds) {
      buffer.writeln('  ${record.rebuildCount.toString().padLeft(5)}  ${record.location}');
    }
    buffer.writeln();
    buffer.writeln('${result.rebuilds.length} location(s) rebuilt.');
  }

  final heap = result.heapUsage;
  buffer.writeln();
  buffer.writeln(
    'Retained heap: ${formatBytes(heap.beforeBytes)} -> ${formatBytes(heap.afterBytes)} '
    '(${heap.deltaBytes >= 0 ? '+' : ''}${formatBytes(heap.deltaBytes)})',
  );

  buffer.writeln();
  buffer.write(formatFrameCapture(splitByWarmup(result.frames, warmup)));

  return buffer.toString();
}
