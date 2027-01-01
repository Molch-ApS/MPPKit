# MPPKit

[![CI](https://github.com/Molch-ApS/MPPKit/actions/workflows/ci.yml/badge.svg)](https://github.com/Molch-ApS/MPPKit/actions/workflows/ci.yml)
[![CodeQL](https://github.com/Molch-ApS/MPPKit/actions/workflows/codeql.yml/badge.svg)](https://github.com/Molch-ApS/MPPKit/actions/workflows/codeql.yml)
[![License: AGPL v3](https://img.shields.io/badge/license-AGPL--3.0-blue.svg)](LICENSE)

Native Swift reading **and writing** of Microsoft Project `.mpp` files, for
macOS and iPadOS. No JVM, no .NET, no Microsoft Project on the
machine.

MPPKit is the file-format layer of [MPP Studio](https://mppstudio.com), a
Microsoft Project companion for Mac and iPad, and is published under the
[GNU AGPL v3](LICENSE).

## Status

| | |
|---|---|
| Reader | Working. Field-for-field identical to MPXJ on a real Microsoft 365 file (200 tasks, 213 links, 11 calendars) and on every file the writer produces. |
| Writer | Working, template-based. Output reads back field-for-field identical in MPPKit **and** in MPXJ, an independent reader. |
| Opened in Microsoft Project | **Verified** in Project Professional (Microsoft 365): the sample opens with outline, dates, durations, units, links, calendars, progress and Gantt as written, and Project's own recalculation matches `Scheduler`'s dates. |

## Why this exists

`.mpp` is the only major legacy Office format with **no published Microsoft
specification**. There is no Swift or Objective-C library for it anywhere — the
Apple-platform apps that read `.mpp` all ship closed-source parsers.

`.mpp` is also not one format but four: MPP8 (Project 98), MPP9 (2000/2002),
MPP12 (2003/2007) and MPP14 (2010 through Microsoft 365). **This package reads
MPP9, MPP12 and MPP14** and writes MPP14; the formats share a compound-file
layout, so the same reader chooses the dialect from the project storage.

## Design

Nothing is hard-coded per Project version. Microsoft Project **reorders the field
map every time it saves**, so two files from the same Project build lay their
records out differently. Accordingly:

- record offsets come from the file's own `Props` field maps;
- fixed-record item sizes are derived from the stream's own header counts;
- flags are read from the file's own meta bitmaps, indexed by the field map;
- durations are read against the file's own *minutes per day*.

### Writing is template-and-patch

A Project file carries ~170 KB of view, table, filter and Gantt-bar definitions
that Project insists on and nobody has specified. `MPP14Writer` therefore starts
from a file Project itself saved, keeps every stream it does not own
byte-for-byte, and rebuilds the task, link, resource, assignment and calendar
tables by cloning the template's own records and patching the fields it
controls.

Any Project-saved file can be the template. The writer never carries the
template's tasks, resources, assignments, links or resource calendars over, and
strips per-record data (notes, custom fields, baselines) from the records it
clones. `MPP14Template.neutralized` additionally replaces what a real schedule
keeps elsewhere — custom-field aliases and lookup values, extra calendars and
their holidays, saved paths, document properties — and
`MPP14Template.makeBlank` turns any file into a clean, reusable template.

## Modules

| Target | Purpose |
|---|---|
| `MPPCFB` | MS-CFB/OLE2 container: reader and writer, OLE property sets |
| `MPPModel` | Format-independent model, working-time arithmetic, scheduler |
| `MPP14` | MPP14 reader and writer, MPP12/MPP9 reader, calendar codec, template tools |
| `MPPGantt` | Gantt geometry, spatial index and timescale, with no UI framework |
| `MPPKit` | Umbrella module re-exporting the four above, plus `SampleProject` |
| `mppdump` | Inspection CLI; writes the sample and blank templates |

## Installation

Swift Package Manager:

```swift
dependencies: [
    .package(url: "https://github.com/Molch-ApS/MPPKit.git", from: "0.13.1"),
],
targets: [
    .target(name: "MyApp", dependencies: ["MPPKit"]),
]
```

Before 1.0, a minor version can break the API; [CHANGELOG.md](CHANGELOG.md)
says what changed. **0.6.0** has one breaking change: `Baseline.cost` is in
currency units, as `ProjectTask.cost` is, not in hundredths. Code that divided
or multiplied it by 100 must stop.

## Usage

```swift
import MPPKit

// Read
let project = try MPP14File(path: "plan.mpp").readProject()
for task in project.tasks {          // outline (ID) order
    print(task.rowID, task.name, task.durationDays, task.start.map(MPPTime.iso) ?? "-")
}

// Edit and write
var p = project
p.tasks[1].name = "Renamed"
try Scheduler.schedule(&p)           // recompute dates after edits
let writer = try MPP14Writer(templateURL: URL(fileURLWithPath: "Samples/Blank-Template.mpp"))
try writer.write(p, to: URL(fileURLWithPath: "plan-edited.mpp"))
```

The model's task type is `ProjectTask`, not `Task`, so it never collides with
Swift Concurrency's `Task` in app code.

### Dates are wall-clock

`.mpp` stores dates as a day count plus tenths of a minute with **no timezone** —
a 07:00 start means 07:00 wherever the file is opened. `MPPTime` converts through
a UTC calendar so wall-clock values round-trip exactly; build dates with
`MPPTime.date(2026, 3, 2, 8)`.

### Durations are project days

`durationDays` and `lagDays` are in days of `Project.minutesPerDay` — the
file's own setting, as Project displays them. On disk everything is tenths of a
minute.

## What is supported

Read and written:

- tasks: outline to any depth, summaries, milestones (including flagged ones
  with a duration), durations in m/h/d/w/mo and elapsed em/eh/ed/ew/emo,
  estimated durations, manual
  scheduling, all eight constraints, deadlines, priority, task type, effort
  driven, percent complete with actuals, task calendars, notes (RTF), custom WBS,
  Text1–30, Number1–20, Date1–10, Flag1–20, baselines 0–10 with the date
  each was saved;
- free slack, a task's Active flag and its early dates, as Project does; the
  scheduler follows an inactive task and measures slack against the early
  dates;
- baselines past 10, without limit, and each baseline's name, lock and who
  saved it, plus which one is current: in custom properties of MPPKit's own
  (`MPPKit.Baselines.000`, …), which Project keeps when it saves;
- custom properties (File › Properties › Custom), read and written as text;
- links: FS, SS, FF, SF with lags and leads in any unit — working, elapsed or a
  percentage of the predecessor — and links on summary tasks;
- inserted subprojects and external tasks: the subproject file, its read-only
  and linked flags, the task's ID in the other plan, Project's unique-ID offset,
  and cross-project links. `Project.expandingSubprojects(loader:)` shows each
  linked subproject's tasks and links under its insertion task, with Project's
  UID remapping, as one plan for viewing and scheduling;
- work, material and cost resources with max units, initials, e-mail, a
  material resource's Material Label, the Available From/To/Units availability
  table, their own calendars and Text1–30, Number1–20, Date1–10, Flag1–20;
  assignments with units, work and progress;
- calendars: Standard edits, holidays and exceptions with their own working
  hours, recurring exceptions (daily, weekly, monthly or yearly, with their
  range) and named work weeks with their own week, any number of base
  calendars;
- recurring tasks: the pattern Project keeps on the summary (daily, weekly,
  monthly or yearly, its interval, days, start/end or count), and the
  occurrences it makes. `Project.addRecurringTask(name:duration:pattern:)`
  builds them, and `Project.setRecurrence(_:of:)` edits the pattern and
  regenerates them on the project calendar. Both `.mpp` and MSPDI's
  `RecurringData` carry the pattern;
- Display on Timeline: which tasks the plan's timeline shows, kept with the
  Gantt view's own timeline data as Project keeps it;
- project: title, start/finish, status date, currency, minutes per day/week,
  days per month, default start/finish times, document properties.

Read only: custom-field lookup values (resolved to their text).

Kept when a file is saved over itself: everything else Project wrote. Tasks,
resources and assignments start from their own records, so cost and rates,
cost rate tables, outline codes, hyperlinks, split tasks,
Cost1–10, Duration1–10, Start/Finish1–10, enterprise fields and assignment
custom fields are saved as they were, as are
custom-field definitions (value lists, formulas, indicators). Fields MPPKit
writes keep Project's bytes while unchanged: notes stay RTF, value-list
entries stay linked, baselines keep their timephased data, a recurrence
pattern keeps Project's own 76 bytes, and an assignment keeps its work, its
own dates and its timephased work (a
contour, overtime, a part-time calendar) until its units or its task's
dates, duration or progress change. `RoundTripTests` saves every file in
the corpus over itself and reads it back. A split task's
timephased work is kept until its dates, work or progress change; then its
work is laid out again around the same gaps (a task with progress is written
in one piece). `KeepTests` and `SplitTaskTests` check this on files Project
saved.

Password protection, read and written as Project does it in Save Options:
the protection password (the plan's streams encrypted with AES-256, from a
SHA-512 key, as in [MS-OFFCRYPTO]'s agile encryption), the write reservation
password (checked and set) and read-only recommended. `Project.open(data:password:)`
unlocks a read password before it reads, throws `MPPError.passwordProtected`
when the password is missing and `MPPError.wrongPassword` when it is wrong,
and sets `Project.isReadOnly` for a file with a write reservation or read-only
recommended. `MPP14File` takes the same password. A protected file is
protected again after the writer builds it. Passwords are never kept. On
Apple platforms the crypto is the system's (`CryptoApple.swift`, CommonCrypto);
Linux and WebAssembly use plain Swift (`CryptoSwift.swift`), which an Apple
build doesn't compile. `ProtectionTests` and `PasswordTests`
check it against plans Project protected, and Project opens the files MPPKit
protects with the same passwords.

Project 2000–2003's own scheme (`MPP9Protection`) is read as well. Its
`Props9` root stream says which protections a file has and holds a 64-byte
password block. The password characters are scattered through that block in a
fixed order, and for a read password every `Props` and `FixedData` stream
under `   19` and `   29` is XORed with one byte (`0xFF ^` the byte in
`Props9` key 0x35400007). The var tables and fixed metas stay plain; no
sample has a non-empty `Fixed2Data`, so that case is left alone.
`MPP9Protection` documents the offsets. What code a write-only file's block
uses is not settled, so such a file opens read-only.

Project's options for a plan (File › Options and Project Information) are
read and written: the scheduling options the scheduler follows (honor
constraint dates, split in-progress tasks, the critical slack limit, multiple
critical paths) on `Project`, and the rest in `ProjectOptions`. Project read
back every option from plans MPPKit wrote; `ProjectOptionsTests` checks the
bytes against a plan Project saved with all of them changed.

Resource levelling's data is read and written, and the scheduler follows it:
each task's levelling delay, can-split and level-individually flags,
preleveled dates and priority; each assignment's delay; each resource's
can-level flag and booking type (committed or proposed); and the plan's level
from and to dates. Project read back every value from a plan MPPKit wrote;
`LevelingFieldsTests` checks a plan Project levelled. `Project.levelResources`
levels as Project's Level Resources does, with its three orders, levelling
within slack, a date range and proposed bookings; `Project.clearLeveling` puts
every delay back to 0. `LevellingTests` checks both against plans Project
saved. Splitting an assignment whose units are above its resource's Max Units
is not created yet; the other delayed work is moved as whole tasks.

Also: Microsoft Project XML (MSPDI) export and import (`MSPDI`), with the same
fields, including the plan's options and the scheduling and levelling fields,
for tools and Project versions that do not read `.mpp`.

Files saved by Project 2007 (MPP12) and Project 2000–2003 (MPP9) are read
through the same `MPP14File` entry point into the same model: tasks, resources,
assignments, calendars, links and the project's properties. MPP12's blocks are
MPP14's with the field maps in the project `Props` stream; MPP9 numbers its
var-data fields differently. Writing them is not supported, and baselines,
outline-code definitions and some of MPP9's per-day calendar edits are not read
yet. Project 98 and earlier are refused with a clear message
(`MPPError.olderFormat`).

Costs are read (standard and overtime rates, cost per use, cost rate tables A
to E with their dates, fixed cost and its accrual, and the costs Project
calculated) and worked out again on save where something they depend on
changed, as Project does: work × the standard rate in force each day, overtime
work at its overtime rate, plus cost per use; a material resource's units
consumed at its rate (a variable rate by the day, or a fixed amount once); a
cost resource's own amount; plus fixed cost, summaries adding up. An
assignment's overtime work is read from the file (`Assignment.overtimeWork`);
a changed value is not written yet.

Custom field formulas are evaluated as Project evaluates them (`Formula`):
field references and renamed fields, literals, every operator and the
documented functions, for a task or a resource. `Project.formulaValues`
evaluates a formula for every task with summary roll-ups, and
`FormulaIndicator` tests a value against a graphical-indicator's criteria.
Reading and writing a formula in a file is not there yet.

Earned value is calculated as Project calculates it (`EarnedValue`):
BCWS, BCWP, ACWP, SV, CV, CPI, SPI, EAC, VAC, TCPI and BAC, with
`Project.earnedValue` giving them for a task (a summary rolled up from its
children), an assignment and the whole plan, at the status date, against the
plan's earned value baseline and each task's method and Physical % Complete.

Resource load is computed as Project computes it: `Project.dailyLoad(of:)` and
`weeklyWork(of:)` give the work day by day and week by week, `loadSpans(of:)`,
`peakUnits(of:)` and `overAllocatedPeriods(of:)` the bookings, and
`isOverAllocated` flags a resource whose day's work is more than Max Units
allow. An assignment's work is spread over its working days on its resource's
calendar and its task's calendar where it has one, flat where the model has no
contour. A task's "Scheduling ignores resource calendars" flag is read and
written; set, the task follows its own calendar and the resource's days off no
longer move it. A fixed-duration task's span stays in its own calendar, so a
resource's leave changes when its work is done, not the task's finish.

Shared resource pools are read and written (`.mpp`; MSPDI has no element for
one, so MPPKit writes its own and Project ignores it). `Project.sharingLink`
holds a sharer's pool path and whether the pool or the sharer takes precedence.
`Project.sharingResources(from:precedence:)` matches the sharer's resources to
the pool's by name, remaps its assignments to the pool's resources and settles
a resource both define by the chosen precedence, and `Project.poolLoad(sharers:)`
adds every sharer's work against each pool resource so over-allocation across
plans shows.

Not yet modelled (kept on save, but not read into `Project` or recalculated):
outline codes, hyperlinks, and timephased assignment contours beyond flat.
Split tasks are read with
their gaps (`splits`: each after so much work, for so long), which move with
the task. Not supported: blank task-sheet rows.

Two things Project enforces that the writer does not check:

- A custom field with a value list (common on Text1–3 in real templates) only
  shows entries from that list; plain text written to it appears blank.
- A task whose own calendar shares no working time with its resources'
  calendars during the task collapses to zero duration when Project
  recalculates.

`Scheduler` is a critical-path scheduler: a forward pass for early dates, a
backward pass for late dates, and as-late-as-possible tasks placed at their
late dates. Float and the critical path follow Project (`Float.swift`): total
float is the smaller of start and finish float **in working time** on the
task's calendar, and a task is critical at float ≤ the plan's critical slack
limit (0 by default) — negative float from a missed deadline included. With
multiple critical paths, the end of every chain is critical. Progress follows
Project too: finished work has no float and holds nothing back; work under way has its late start at its actual
start, float only at its finish, and holds its predecessors only to where its
own work has reached. A fixed-units task keeps its work when its units change,
and an effort-driven task keeps its work when a resource is added. Constraints
hold as Project holds them: `SNLT`/`FNLT` and `MSO`/`MFO` keep their date
against a link while the plan honours constraint dates, and
`Project.constraintConflicts` gives the date the links wanted; with the option
off the links win. On a summary, Project keeps a Start No Earlier Than (it
moves the subtasks) and a Finish No Later Than (it caps their late dates
without moving them); it rejects the other constraint types there. Resource
levelling is a separate pass (`Project.levelResources`).

### Against Project's own results

`mppdump schedcheck <file.mpp>` reschedules a Project-saved file and compares
every task's dates, late dates and the critical path with what Project stored
(`SCHEDCHECK_LIST=n` lists differences, `SCHEDCHECK_ROW=<id>` traces one task
and its successors). `SchedulingTests.testScheduleMatchesProjectOnSavedFiles`
asserts the same over `Fixtures/` and any files listed in
`MPPKIT_REFERENCE_LIST`. On 47 real plans, compared with the dates Project
shows once it has opened them, start and finish match on every task in 38 and
every date, late dates included, in 20; most of the rest differ in a few late
dates. A Project 2010 file can have no 1408 in its field map; its tasks'
mode is the older Task Mode field 1280, read at that field's own place in
the file's second bitmap. The late dates a file stores can be out of date
(Project works them out again on open), so compare with what Project shows
when in doubt. Only use
files Project saved last: a file saved by MPP Studio carries MPPKit's own late
dates.

`mppdump schedbench <file.mpp | synthN>` times the scheduler: about 9 ms for
2 000 tasks and 46 ms for 10 000 (release build).

## The sample project

`Samples/MPPKit-Feature-Sample.mpp` exercises every feature above (see
`SampleProject.swift` for the map of feature → task). It contains no real
project data and is safe to share. `Samples/Blank-Template.mpp` is a clean
writer template. Regenerate both from any Project-saved file:

```
swift run mppdump sample   <any.mpp> Samples/MPPKit-Feature-Sample.mpp
swift run mppdump template <any.mpp> Samples/Blank-Template.mpp
```

## The `mppdump` CLI

```
swift run mppdump tree      <file.mpp>   # container tree with stream sizes
swift run mppdump props     <file.mpp>   # Props keys, sizes, type codes
swift run mppdump fieldmap  <file.mpp>   # per-entry block / offset / category
swift run mppdump meta      <file.mpp>   # item sizes and record counts
swift run mppdump tasks     <file.mpp>
swift run mppdump resources <file.mpp>
swift run mppdump relations <file.mpp>
swift run mppdump calendars <file.mpp>
swift run mppdump strings   <file.mpp>   # readable text per stream: what a file carries
swift run mppdump json      <file.mpp>   # the whole parsed project
swift run mppdump xml       <file.mpp> <out.xml>   # Microsoft Project XML
swift run mppdump schedcheck <file.mpp>  # MPPKit's schedule vs Project's saved one
swift run mppdump schedbench <file.mpp|synth5000>  # scheduler timing
swift run mppdump synthfile <template.mpp> <out.mpp> 5000   # a large test plan
swift run mppdump check     <file.mpp>...  # the rules Project's own files keep
swift run mppdump fixbits   <in.mpp> <out.mpp>   # repair meta bits, nothing else
```

`tree`, `props` and `fieldmap` are how a **new** Project release gets diagnosed:
they show the structures the file publishes about itself, which is exactly what
the parser keys off.

## Building and testing

```sh
swift build            # add --disable-sandbox if SwiftPM cannot nest a sandbox
swift test
```

Model, scheduler, calendar-codec, notes and container tests need nothing. The
reader and writer tests run against any `.mpp` dropped into `Fixtures/`
(git-ignored, since real files embed the author's name and machine path) and
skip cleanly when none is present. With a fixture they check, among other
things, that the sample round-trips every field, that nothing from the template
leaks into written files, and that the neutraliser only ever rewrites text in
structures it does not rebuild.

### Independent check against MPXJ

`Tools/mpxj-oracle/oracle.sh <file.mpp>` diffs MPPKit's reading of a file
against MPXJ's, field by field. It needs a JRE and a venv with
`pip install mpxj jpype1`; see the script header. MPXJ is LGPL and runs only as
an external tool here — it is never linked.

### Files Microsoft Project saved

A round trip through MPPKit cannot show a rule that the reader and the writer
both get wrong, and the samples were written by MPPKit. `Tools/ci/fetch-corpus.sh`
downloads the 36 Project 2010 and 2013 files from MPXJ's test corpus, at a
pinned commit, into `Corpus/`. Against them:

- `ConformanceTests` and `mppdump check` hold the corpus, the samples and what
  the writer produces to the rules Project's files keep
  (`MPP14File.conformanceIssues`): today, that a var-data field's meta bit is
  set exactly when the record has a value for it. Project shows a value whose
  bit is clear as empty.
- `Tools/ci/corpus-oracle.sh` runs the MPXJ oracle on the corpus and fails on
  any difference not listed in `Tools/ci/corpus-known-differences.txt`. Each
  listed line is an open reader question; remove it once resolved.

### Continuous integration

Every pull request and every push to `main` runs, on GitHub's macOS runners:

- `swift build` (warnings are errors) and `swift test` on the current and the
  previous macOS image, once per file in `Samples/`, so the fixture-based reader
  and writer tests run instead of skipping;
- a build of `MPPKit` for iPadOS;
- the MPXJ oracle on every sample and on files the writer produces in the same
  run (the feature sample, a blank template and a 500-task synthetic plan),
  failing on any difference;
- the Project-saved corpus: `ConformanceTests` in every test run, `mppdump
  check` on the corpus, the samples and the written files, and the MPXJ oracle
  on the corpus against its list of known differences;
- a licence-header check and CodeQL.

`main` only accepts pull requests whose checks all pass. Pushing a version tag
such as `0.2.0` on `main` reruns CI and publishes a GitHub release.

## Used in MPP Studio

[MPP Studio](https://mppstudio.com) is built on MPPKit: it opens, edits and
saves `.mpp` files on Mac and iPad, with a Gantt chart, a locked plan and daily
progress against it. If you need `.mpp` files on a Mac or an iPad rather than a
library, that is the place to start.

## Licence

MPPKit is free software, released under the
[GNU Affero General Public License version 3](LICENSE) (`AGPL-3.0-only`).
Copyright © 2026 Henrik Petersen.

You may use, change and share it under the terms of the AGPL. In short, if you
distribute software that includes MPPKit, or let people use it over a network,
that software must also be released under the AGPL with its source code.

Versions 0.2.0 and earlier were released under the GNU General Public License
version 3 (`GPL-3.0-only`), and copies of those versions stay under it.

## Contributing

Bug reports are very welcome, above all `.mpp` files that MPPKit reads or
writes wrongly. See [CONTRIBUTING.md](CONTRIBUTING.md), including how to share
a file without sharing its contents.

## Thanks

Thanks to James ([@cschanhniem](https://github.com/cschanhniem)) for reviewing MPPKit
and helping build and maintain it.

## Attribution

The MPP14 format knowledge here is a Swift port of the MIT-licensed
[pymppwriter](https://github.com/kevinmcaleer/pymppwriter) reverse engineering.
See `THIRD_PARTY_NOTICES.md` for the full breakdown of what came from where,
including why LGPL MPXJ was used only as a behavioural oracle.
