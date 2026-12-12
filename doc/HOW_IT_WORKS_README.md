# How fluttr_scope works: diagrams explained simply

This file explains the whole tool with 8 diagrams. Each diagram comes with a
plain-language explanation. The diagrams are written in **Mermaid**, so GitHub
and VS Code's Markdown preview draw them automatically.

---

## The idea in one lines

fluttr_scope checks a Flutter app in two ways. It **reads the code** to find
problems, and it **runs the app** to see which of those problems actually
matter. Then it puts the two results together.

### An example to explain it

Think of a doctor:

- **Reading the code** is like a doctor reading your medical history. They might
  spot 100 *possible* problems.
- **Running the app** is like the doctor doing a live check-up while you walk
  around.
- **Joining them** is like saying, *"Of those 100 possible problems, these 3 are
  actually happening right now, so fix them first."*

Normal tools like `flutter analyze` only read the code. They give you thousands
of warnings and can't tell you which ones matter. That's the problem
fluttr_scope solves.

### Words used in this file

| Word | Meaning |
|---|---|
| **Finding** | One problem the tool found, with its exact place in the code |
| **Static** | Checking the code *without* running it |
| **Runtime** | Checking the app *while it runs* |
| **Rebuild** | A widget redrawing itself. Too many rebuilds make the app slow |
| **Frame** | One picture on the screen. A phone draws about 60 per second; a slow frame looks laggy |
| **Dart VM** | The engine that runs Dart code. fluttr_scope connects to it to watch the app |
| **Flow** | A small test script that taps and scrolls through the app the same way every time |
| **CI** | GitHub automatically running checks on every code push |
| **Exit code** | A number the tool returns when it finishes: 0 = fine, other numbers = problem |

---

## Diagram 1: The big picture

```mermaid
flowchart TB
    U(["Developer / CI"]) --> CLI["bin/fluttr_scope.dart<br/>CommandRunner"]
    CLI -->|--version| V["print packageVersion → exit 0"]
    CLI -->|bad args| E64["UsageException → exit 64"]
    CLI -->|bad fluttr_scope.yaml| E2["ConfigException → exit 2"]

    CLI --> A["analyze"]
    CLI --> S["security"]
    CLI --> M["measure"]
    CLI --> C["correlate"]
    CLI --> P["prioritize"]
    CLI --> CMP["compare"]

    subgraph STATIC["STATIC SIDE: reads your code"]
        ENG["AnalysisEngine<br/>50 Flutter rules on resolved AST"]
        MAN["Manifest scanner<br/>AndroidManifest.xml / Info.plist"]
        OSV["Dependency audit<br/>pubspec.lock → OSV.dev"]
    end

    subgraph RUNTIME["RUNTIME SIDE: runs your app"]
        DRV["RuntimeDriver<br/>flutter run + Dart VM service"]
        MR["measureMultipleRuns<br/>N launches, valid vs invalid runs"]
    end

    A --> ENG
    A -. "--dependency-audit" .-> OSV
    S --> MAN & OSV & ENG
    M --> MR --> DRV
    C --> ENG
    C --> DRV
    P --> ENG & MAN & OSV
    P --> MR

    ENG & MAN & OSV --> F[("List&lt;Finding&gt;<br/>rule, severity, category,<br/>file:line:column")]
    DRV --> R[("MeasurementResult<br/>rebuilds by location, frames,<br/>heap delta, executed lines")]

    F --> JOIN{{"JOIN on exact<br/>file:line:column"}}
    R --> JOIN
    JOIN --> OUT["Reports: console / JSON / SARIF / HTML<br/>+ exit code"]
```

### What it shows

**1. Developer / CI → CommandRunner.**
A developer types a command, or CI runs it automatically. The CommandRunner is
the entry point: it reads the command and sends it to the right part of the
tool. It also handles mistakes:

- `--version` prints the version and exits with 0.
- A wrong command exits with error code **64**.
- A broken settings file (`fluttr_scope.yaml`) exits with error code **2**.

**2. The 6 commands.**

| Command | What it does, simply |
|---|---|
| `analyze` | Reads the code and finds problems |
| `security` | Checks for security issues and gives a verdict: secure or not |
| `measure` | Runs the app and records how it behaves |
| `correlate` | Matches code problems with what happened while the app ran |
| `prioritize` | Runs the app and ranks problems by what to fix first |
| `compare` | Compares before and after a fix to show it helped |

**3. Static side: reading the code without running it.**

- **AnalysisEngine:** 50 rules that look for Flutter mistakes, such as a memory
  leak, calling `setState` after the screen closed, or a password left in the
  code.
- **Manifest scanner:** checks the Android and iOS settings files for unsafe
  options.
- **Dependency audit:** checks the packages the app uses against OSV.dev, a
  public database of known security holes.

These three produce a **list of findings**. Each finding records which rule
caught it, how serious it is, and its exact place in the code
(`file:line:column`).

**4. Runtime side: running the app.**

- **RuntimeDriver:** starts the app on a phone or emulator and connects to the
  Dart VM. While the app runs, it records how many times each widget rebuilt,
  how long each frame took, how much memory grew, and which lines of code ran.
- **measureMultipleRuns:** runs the app several times (3 by default), because one
  run can be unlucky. It throws away bad runs, such as ones that crashed or
  recorded too few frames.

**5. The join: the most important part.**
Both sides record **the exact same location**, `file:line:column`.

- A static finding says: *"Problem at `home.dart`, line 30, column 7."*
- Flutter labels every widget with where it was created in the code, so the
  runtime data says: *"The widget at `home.dart`, line 30, column 7 rebuilt
  1,230 times during slow frames."*

The locations match exactly, so the tool connects them **with no guessing**.

**6. Output.**
Results come in 4 formats: **console** (text in the terminal), **JSON** (for
other programs), **SARIF** (shown in GitHub's Security tab) and **HTML** (a web
page report). The tool also returns an exit code so CI can block bad code.

---

## Diagram 2: `analyze` (reading the code)

```mermaid
flowchart TB
    start(["fluttr_scope analyze [path]"]) --> cfg["loadProjectConfig<br/>fluttr_scope.yaml: rules on/off,<br/>excludes, severity overrides"]
    cfg --> coll["AnalysisContextCollection<br/>(package:analyzer)"]
    coll --> loop{"for each .dart file"}
    loop --> excl{"generated or excluded?<br/>*.g.dart, *.freezed.dart,<br/>*.mocks.dart, config excludes"}
    excl -->|yes| loop
    excl -->|no| res["getResolvedUnit<br/>fully typed AST"]
    res --> sup["Suppressions.parse<br/>// ignore: fluttr_scope/rule_id<br/>// ignore_for_file: ..."]
    sup --> rules["Run each enabled rule.check()"]

    subgraph RULES["50 rules in lib/src/static/rules"]
        direction LR
        perf["Performance<br/>missing_const, shrinkwrap,<br/>setState in build/list,<br/>animation rebuilds"]
        corr["Correctness<br/>dispose_missing,<br/>missing_mounted_check,<br/>FutureBuilder misuse,<br/>layout/flex constraints"]
        sec["Security<br/>hardcoded_secret, weak hash,<br/>insecure cert/storage,<br/>SQL injection, logging secrets"]
        a11y["Accessibility<br/>semantics / labels"]
    end
    rules --> RULES
    RULES --> drop{"suppressed on<br/>that line?"}
    drop -->|yes| loop
    drop -->|no| acc["add Finding"]
    acc --> loop
    loop -->|done| apply["config.apply<br/>(severity overrides, filters)"]

    apply --> dep{"--dependency-audit?"}
    dep -->|yes| osv["auditDependencies → OSV.dev"]
    dep -->|no| fix
    osv --> fix{"--fix?"}
    fix -->|yes| plan["planFixes: build SourceEdits,<br/>check they don't add compile errors,<br/>writeFixes → exit 0"]
    fix -->|no| base{"baseline?"}
    base -->|--write-baseline| wb["Baseline.fromFindings.save<br/>match key: rule + file + message<br/>+ text of flagged line"]
    base -->|baseline exists| fn["Baseline.filterNew<br/>keep only NEW findings"]
    base -->|none| fmt
    fn --> fmt{"--format"}
    fmt --> con["console"] & js["json"] & sarif["SARIF (GitHub code scanning)"] & html["HTML report"]
    con & js & sarif & html --> exit{"exit code"}
    exit -->|any error| x1["1"]
    exit -->|warning + --fatal-warnings| x1
    exit -->|info + --fatal-infos| x1
    exit -->|otherwise| x0["0"]
```

### What it shows

1. **Load settings.** It reads `fluttr_scope.yaml`, where you can turn rules on or
   off, skip folders, or change how serious a rule is.
2. **Go through every Dart file.** It skips generated files (`*.g.dart`,
   `*.freezed.dart`, `*.mocks.dart`), because nobody writes those by hand.
3. **Understand the code fully.** It uses Dart's own analyzer to turn each file
   into a "resolved AST": a tree of the code where every type is known. So a rule
   knows that `controller` is a `PageController`, not just a word.
4. **Respect ignore comments.** If the developer wrote
   `// ignore: fluttr_scope/rule_id`, that finding is hidden, just like Dart's own
   lints.
5. **Run the 50 rules** in 4 groups: **performance**, **correctness**,
   **security** and **accessibility**.
6. **Optional extras:**
   - `--dependency-audit` also checks packages against OSV.dev.
   - `--fix` repairs simple problems automatically. Before saving, it checks the
     fix doesn't break the code.
   - **Baseline:** a big old project may already have 500 findings.
     `--write-baseline` saves them as "known", and later runs report only **new**
     findings. Findings are matched by the text of the line, not its line number,
     so adding code above a known finding doesn't make it look new.
7. **Output and exit code.** Errors give exit code 1. Warnings and infos give 1
   only if you ask (`--fatal-warnings`, `--fatal-infos`). Otherwise 0.

---

## Diagram 3: `security` (one clear verdict)

```mermaid
flowchart LR
    s(["fluttr_scope security"]) --> eng["AnalysisEngine<br/>all rules, keep only<br/>Category.security findings"]
    s --> man["scanManifests<br/>AndroidManifest.xml (main + debug)<br/>and Info.plist settings"]
    s --> dep["auditDependencies"]
    dep --> lock["parse pubspec.lock<br/>(exact locked versions)"]
    lock --> q["POST api.osv.dev/v1/querybatch"]
    q --> det["GET /v1/vulns/{id}<br/>for each hit"]
    det --> cve["Finding per known CVE"]
    eng & man & cve --> sum["summarizeSecurity"]
    sum --> v{"verdict"}
    v -->|no findings| ok["SECURE"]
    v -->|only warning/info| na["NEEDS ATTENTION"]
    v -->|any error:<br/>secret or CVE| crit["NOT SECURE"]
```

### What it shows

The security command looks in **three places at once**:

1. **The code:** passwords or API keys written in the code, weak encryption,
   unsafe SQL queries, secrets printed to logs, and so on.
2. **The app settings files:** `AndroidManifest.xml` and `Info.plist`, for
   unsafe options.
3. **The packages the app uses:** it reads `pubspec.lock` (the exact version of
   every package) and asks **OSV.dev**, a free public database of known security
   holes (called CVEs), whether any of those versions has a known problem.

Then it gives **one simple answer** instead of a long confusing list:

| Verdict | Meaning |
|---|---|
| ✅ **SECURE** | Nothing found |
| ⚠️ **NEEDS ATTENTION** | Only smaller issues worth a look |
| ❌ **NOT SECURE** | A serious issue: a leaked secret or a known security hole in a package |

---

## Diagram 4: `measure` (what happens inside one run)

```mermaid
sequenceDiagram
    autonumber
    participant FS as fluttr_scope (RuntimeDriver)
    participant FR as flutter run (debug)
    participant APP as Your app on device/emulator
    participant VM as Dart VM service
    participant FL as Flow (integration_test, optional)

    FS->>FR: Process.start("flutter run -d DEVICE --no-devtools [-t flow] [extra args]")
    FR->>APP: build + install + launch
    FR-->>FS: stdout line with VM service URI
    Note over FS: Fails fast if flutter run exits first,<br/>or times out after 5 min (AppLaunchException)
    FS->>VM: connect over WebSocket
    FS->>VM: streamListen(Extension)
    FS->>VM: wait for ext.flutter.inspector.trackRebuildDirtyWidgets
    FS->>VM: read heap (forced GC first): "before"
    FS->>VM: enable rebuild tracking
    alt with --flow
        FL->>VM: registers flow-start extension, waits
        FS->>VM: call flow-start: recording begins
        FL->>APP: taps, scrolls, text entry
        APP-->>VM: Flutter.RebuiltWidgets / Flutter.Frame events
        FL->>VM: fluttrScopeDone(): recording ends
        Note over FS: --seconds is the time limit.<br/>Timed-out flow → run marked invalid
    else no flow
        APP-->>VM: events for a fixed --seconds window (you interact by hand)
    end
    VM-->>FS: rebuild counts per widget creation location
    VM-->>FS: per-frame build + raster time
    FS->>VM: disable tracking, read heap: "after"
    FS->>VM: source report → which lines executed
    FS->>FR: quit app
    FS-->>FS: MeasurementResult
```

### What it shows

This diagram reads **top to bottom, like a conversation** between fluttr_scope,
Flutter, the app, the Dart VM and the optional flow.

1. **Start the app.** fluttr_scope runs `flutter run` on the phone or emulator,
   in **debug mode**.
2. **Find the "back door".** When the app starts, Flutter prints a web address for
   the **Dart VM service**. fluttr_scope reads that address and connects to it.
   Through it, fluttr_scope can watch everything inside the running app.
   - If the app fails to build, the tool stops right away and shows the error.
     If the app takes more than 5 minutes to start, it gives up.
3. **Get ready.** It waits until Flutter's rebuild counter is available, records
   how much memory the app uses ("before"), and turns on rebuild counting.
4. **Use the app.** There are two ways:
   - **With a flow:** a small test script taps and scrolls through the app. It
     waits for fluttr_scope's signal before starting, so app startup isn't
     counted. When it finishes, it sends a "done" signal. Every run does
     **exactly the same thing**, so runs are fair to compare.
   - **Without a flow:** the tool records for a fixed number of seconds while you
     use the app by hand.
5. **Collect the data.** While the app is used, the VM reports how many times each
   widget rebuilt (by its exact place in the code) and how long each frame took
   to draw.
6. **Finish.** It records memory again ("after"), so the difference shows memory
   growth. It asks which lines of code actually ran, then closes the app.

> **Why debug mode?** Flutter only counts widget rebuilds in debug mode. That
> counting code is removed from release builds. (`measure --profile` exists too,
> but it gives frame timing only.)

---

## Diagram 5: `measure --runs N` (many runs, fair results)

```mermaid
flowchart TB
    st(["measureMultipleRuns(runs = N)"]) --> i{"run i of N"}
    i --> d["RuntimeDriver.measure()"]
    d -->|launch failed| inv["InvalidRun(reason)"]
    d --> cov["merge executed lines<br/>(counts even if run is idle)"]
    cov --> fc{"flow completed<br/>in time?"}
    fc -->|no| inv
    fc -->|yes| warm["splitByWarmup<br/>drop first --warmup seconds"]
    warm --> min{"≥ 10 steady-state<br/>frames?"}
    min -->|no| inv
    min -->|yes| ra["RunAnalysis<br/>over-budget %, slowest frame,<br/>build/raster stats, rebuilds,<br/>heap delta, widget frame impact"]
    ra --> i
    inv --> i
    i -->|done| sum["MultiRunSummary<br/>median across valid runs,<br/>valid vs requested count"]
    sum --> var["diagnoseVariance<br/>Did the app do the same work each run?<br/>same work + different timing → device noise<br/>different work (≥1.5x) → app behaviour"]
    var --> rep["console / JSON / HTML"]
    rep --> save[("save JSON for compare")]
```

### What it shows

One run isn't trustworthy. The phone might have been busy with something else.
So the tool runs the app several times and checks each run:

1. **Did the app start?** If not, the run is marked **invalid**, with the reason.
2. **Save which lines ran.** This is kept even if the run is invalid for timing.
3. **Did the flow finish in time?** If not, the run only measured part of the
   flow, so it's invalid.
4. **Skip the startup.** The first few seconds (`--warmup`, 2 seconds by default)
   are slow because the app is loading, so they're left out.
5. **Enough frames?** A run needs at least **10 frames** after warm-up. Fewer than
   that is too little data, so the run is invalid.
6. **Good run → analyse it:** how many frames were too slow (the "over-budget
   %"), the slowest frame, rebuild counts, memory growth, and which widgets were
   busy during slow frames.

At the end it takes the **median** (the middle value) across good runs, and says
honestly how many runs were good out of how many were tried.

**Variance diagnosis:** if the runs differ, the tool explains why:

- **Same work but different speed** means the **phone** was the cause (device
  noise).
- **Clearly different work** (1.5 times or more) means the **app** behaved
  differently.

The result can be saved as JSON and used later by `compare`.

---

## Diagram 6: `prioritize` (what to fix first)

```mermaid
flowchart TB
    p(["fluttr_scope prioritize [--flow f] [--runs 3]"]) --> dev["detectDevice<br/>(or --device)"]
    dev --> sf["Static findings<br/>engine + manifests + OSV"]
    sf --> mm["measureMultipleRuns"]
    mm --> chk{"any valid run<br/>or coverage?"}
    chk -->|none| fail["'No run completed' → exit 1"]
    chk -->|coverage only| note["note: rank by 'did it run' only"]
    chk -->|yes| agg["aggregate widget frame impacts<br/>across runs (median)"]
    note --> tri
    agg --> tri["triageFindings<br/>look up each finding's file:line:col"]
    tri --> t{"runtime evidence"}
    t -->|"perf finding whose widget rebuilt<br/>during slow frames"| hot["🔥 HOT"]
    t -->|"its line executed"| ran["RAN"]
    t -->|"loaded but never ran /<br/>file never loaded"| nr["NOT RUN"]
    t -->|"manifest, pubspec.lock,<br/>constants, tests"| ns["NO SIGNAL"]
    hot & ran & nr & ns --> sort["sort: tier, then severity,<br/>then rebuild count"]
    sort --> out["console / JSON / HTML<br/>ranked fix list → exit 0"]
```

### What it shows

This is the **main feature**: everything comes together here.

1. **Find the phone.** If only one phone or emulator is connected, it's picked
   automatically.
2. **Read the code:** all static findings (code rules, settings files, packages).
3. **Run the app** several times (Diagram 5).
4. **If no run worked,** it stops with an error. If runs were too short for
   timing, it still ranks findings by "did this code run".
5. **Put every finding into one of 4 groups**, by looking up its exact
   `file:line:column` in the runtime data:

| Group | Meaning | Example |
|---|---|---|
| 🔥 **HOT** | A performance problem on a widget that rebuilt **during slow frames** | `setState` in an animation listener, widget rebuilt 1,230 times |
| **RAN** | The code with the problem **actually ran** | A missing `mounted` check on a screen you visited |
| **NOT RUN** | The code was **never used** during the test | A bug on a settings page nobody opened |
| **NO SIGNAL** | Can't be measured by running | A settings file, `pubspec.lock`, a constant |

6. **Sort:** HOT first, then RAN, then NOT RUN, then NO SIGNAL. Inside each group,
   more serious problems come first, then those with more rebuilds.

**Result:** instead of 183 equal-looking warnings, you get a list where the
first item is the one really slowing down your app.

---

## Diagram 7: `correlate` and `compare`

```mermaid
flowchart LR
    subgraph CORRELATE["correlate: one run, raw join"]
        c1["static findings"] --> cj["Correlator<br/>exact file:line:column match"]
        c2["one measure run<br/>RebuildRecords"] --> cj
        cj --> c3["findings + rebuild evidence attached<br/>(no severity change)"]
    end

    subgraph COMPARE["compare: did my fix help?"]
        b["before.json<br/>(measure --runs N --format json)"] --> cm["compareMeasurements"]
        a["after.json"] --> cm
        cm --> rule{"per metric"}
        rule -->|"fewer than 3 valid runs a side"| tf["TOO FEW RUNS"]
        rule -->|"every after-run beats every before-run"| bt["BETTER"]
        rule -->|"every after-run worse"| wr["WORSE"]
        rule -->|"ranges overlap"| nc["NO CLEAR CHANGE"]
        cm --> files["per-file rebuild changes<br/>(ignore tiny % changes)"]
    end
```

### What it shows

**`correlate`** is the simple version of the join. It takes the static findings
and **one** run, and attaches rebuild numbers to findings at the same
`file:line:column`. It doesn't change how serious a finding is. It only adds the
evidence.

**`compare`** answers **"Did my fix actually help?"**

1. Measure the app **before** the fix and save it (`before.json`).
2. Fix the code, measure **again** and save it (`after.json`).
3. `compare` checks each number (slow frames, rebuilds, memory) and gives one of
   4 answers:

| Answer | Rule |
|---|---|
| **BETTER** | **Every** after-run beat **every** before-run |
| **WORSE** | Every after-run was worse |
| **NO CLEAR CHANGE** | The results overlap, so the difference could be luck |
| **TOO FEW RUNS** | Fewer than 3 good runs on a side, so it refuses to judge |

Why so strict? With 3 runs on each side, "all after-runs beat all before-runs"
happens by pure luck only **1 time in 10**. So when the tool says BETTER, it's
believable. It also ignores tiny changes in single files, because small random
changes always appear somewhere.

---

## Diagram 8: The typical workflow

```mermaid
flowchart LR
    a["1. analyze<br/>50 checks"] --> b["2. security<br/>one verdict"]
    b --> c["3. prioritize<br/>run app, rank findings"]
    c --> d["4. fix the 🔥 ones"]
    d --> e["5. measure --runs 3<br/>before & after"]
    e --> f["6. compare<br/>proof it got better"]
    f --> g["7. CI: analyze --format sarif<br/>+ baseline: fail only on NEW findings"]
```

### What it shows

How a developer uses the tool from start to finish:

1. **`analyze`:** find all code problems.
2. **`security`:** get a yes or no on security.
3. **`prioritize`:** run the app and see which problems really matter.
4. **Fix** the 🔥 HOT ones first.
5. **`measure`:** measure before and after the fix.
6. **`compare`:** **prove** the fix made the app faster.
7. **CI:** add `analyze` to GitHub so every new code push is checked. With a
   baseline, only **new** problems fail the build, so old ones don't block the
   team.

---

## Explaining it to a teacher (about 30 seconds)

> "Normal Flutter analyzers only read the code, so they report thousands of
> warnings and can't tell which ones matter. My tool, fluttr_scope, does two
> things. First, it reads the code with 50 Flutter-specific rules plus security
> checks. Second, it actually runs the app and records which widgets rebuild,
> which frames are slow, and which lines of code ran. Flutter tags every widget
> with its exact file, line and column, and my rules report that same position.
> So I can join the two results exactly, without guessing. That way the tool
> tells you, for example: this warning is on a widget that rebuilt 1,230 times
> during slow frames, so fix it first. And this other warning is on code that
> never even ran. Then `compare` proves the fix helped, using several runs so the
> result isn't luck."

## Likely questions and answers

- **Why run the app more than once?** One run can be slow by bad luck, for
  example if the phone was busy. Several runs with medians separate real
  problems from random noise.
- **Why debug mode?** Flutter only counts widget rebuilds in debug mode. That
  counting code is removed from release builds.
- **What's a flow?** A small test script that taps and scrolls through the app
  the same way on every run, so the runs are fair to compare.
- **How do the two sides connect?** Both use the same key, `file:line:column`.
  Flutter records where each widget was created, and the rules report the same
  place, so the match is exact.
- **Is it safe to add to an app?** Yes. It's added as a dev dependency
  (`flutter pub add --dev fluttr_scope`), so it's never shipped inside the real
  app.
