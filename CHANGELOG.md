# Changelog

Each release is also on [GitHub](https://github.com/Molch-ApS/MPPKit/releases),
with every pull request in it. Releases before 0.6.0 are described only there.

## Unreleased

### Added

- `GanttLayout(project:…, plan:)`: the whole plan's first start and last finish, for a
  project that holds only some of its tasks (a filter). Row 0 then spans the plan, as the
  project's Start and Finish do. It ended at the last task shown.

### Fixed

- Project XML with a task that finishes before it starts couldn't be written as .mpp:
  the whole plan was refused. Its Start is kept and its Finish worked out from the
  Duration, and a milestone finishes when it starts. `Repairs.repairedFinishes` counts them.
  A task with a calendar of its own gets its Finish from that calendar; a test now covers
  it. Thanks to [@cschanhniem](https://github.com/cschanhniem) for the review that found it.

## 0.14.7

### Added

- `MSPDI.reading(_:)` gives the plan and `Repairs`: how many rows got a new UID, and how
  many dates, durations and percentages couldn't be read.

### Fixed

- Project XML from scripts and other tools reads as it is meant: `true` and `false` for
  1 and 0, dates without a time or seconds, or with the day or month first where the file
  shows which, durations like `P5D` and `3 days`, `50%`, link types in words, and UIDs that
  are words, missing or start at 0. What could be read two ways isn't guessed.
- Two tasks or resources with the same UID (XML, MPX or a damaged .mpp): the second gets a
  new one. It was lost, and a plan without dates stopped the scheduler.
- Damaged files that stopped the program: a working time after 24:00, a count that
  overflowed on 32-bit platforms, and very large numbers in MPX.
- Project XML with an amount over 21 million stopped the program where `Int` has 32 bits
  (WebAssembly). So did, everywhere, a percentage, a year or a number of days in a month
  in MPX that no plan has, and a task whose parent isn't in the plan.
- Writing an .mpp whose custom field names were damaged could take forever.
- `loadSpans(of:)` is fast for a resource with thousands of assignments.

## 0.14.6

### Added

- Public holidays for Poland, Austria and Switzerland, with Corpus Christi and the
  other feasts that move. A `HolidayDay` can have the first year it is a day off
  (`since`): Christmas Eve in Poland, from 2025.

## 0.14.5

### Changed

- Password-protected plans: on Apple platforms SHA-1, SHA-512 and AES come from the
  system (CommonCrypto), and MPPKit's own code for them isn't compiled in. Linux and
  WebAssembly keep the Swift code. The files are the same.

### Fixed

- Linux and WebAssembly: document properties and notes in a Windows code page
  (1250 to 1254) read and write as they do on Apple platforms. Foundation has
  no such code pages there, so "Zoë" in a plan's title was written as "ZoÃ«",
  and "€", "’" and "–" in a note were lost.
- A material keeps its quantity. Recalculating, saving a baseline and writing
  .mpp or Project XML took it for work and changed it with the task's duration
  or percent complete: 4 tons became another amount, and so did their cost. A
  fixed amount now stays, and an amount per day follows the duration.

## 0.14.4

### Added

- `Project.variances(slot:)`: Start and Finish Variance for every task of a table
  in one pass. Asking by uid searches the plan and builds the calendar for each
  task, so a table of 4,000 tasks took over four times as long to draw.

### Changed

- Linking a phase builds the dependency graph once, not once for each task under it.

## 0.14.3

### Fixed

- Project XML and MPX: a task's link to itself is left out as the file is read,
  like a link to a task the file doesn't have. A file from another tool with
  such a link didn't open at all ("task 47 cannot depend on itself"; in MPX,
  "dependency cycle"). A cycle through several tasks is still
  refused (#65).

## 0.14.2

### Fixed

- Free float skips a link to a task that isn't in the plan, where it stopped
  the program (#64).

## 0.14.1

### Fixed

- Resource calendars in new files: a file built from a Microsoft 365 template
  flags a resource calendar's definition in byte 8 (0x40), where Project 365
  reads it, so a resource's leave counts. Files from older
  templates keep byte 9 (0x01). Checked in Project 365: the task finishes on
  the right day and the exception stays after a save.

## 0.14.0

### Added

- Password-protected plans open with their password:
  `Project.open(data:password:)` (and `MPP14File(data:password:)`,
  `path:password:`, `bytes:password:`) unlocks a read password before reading.
  A missing password throws `MPPError.passwordProtected`, a wrong one
  `MPPError.wrongPassword`, and `Project.isReadOnly` is set for a write-only
  file or one that recommends read-only. Project 2000–2003's read password is
  read too (`MPP9Protection`), including its XORed `Props` and `FixedData`
  streams; a write-only MPP9 file opens read-only because its verifier code is
  not settled. Checked against `password-protected-mpp9.mpp` and a Project
  2019 file saved with the protection password `pass`.
- Views and tables: `Project.views` keeps each view's name, kind and
  screen type and the table it shows, and `Project.tables` each table's name,
  whether it is a task or resource table, and its columns in order with the
  field they show (Project's native field id), width, stored heading and
  alignment. Read from MPP14's `   214/CV_iew` and `   214/CTable`. Checked
  against the Project-saved `Corpus/mpp14timephasedsegmentsmanualoffsets.mpp`,
  `mpp14timephased2.mpp` and `mpp14enterprise.mpp` files.

### Fixed

- Task Type, Effort-driven, Work, Duration and assignment Units: a
  plan recalculated with no edit keeps every value Project saved to the
  minute, for all three task types and for units at 25 %, 50 %, 63 %, 100 %,
  125 % and 150 %. MSPDI's task `Work` is now read rather than left at zero,
  so an XML plan keeps the total work Project stored, including hours a
  resource calendar took out. Checked against the Project-saved
  `Corpus/mpp14timephased`, `mpp14timephasedsegments`,
  `mpp14assignmentfields`, `mpp14assignmentcustom`, `mpp14resource` and
  `mpp14baseline` files and their MSPDI twins where Project saved one, and
  the fixed-units, effort-driven and fixed-duration plans in
  `Tests/Files/ResourceCalendars`.
- Task Mode in Project 2010 files: a file whose field map has no
  1408 saves the task's manual flag in the Task Mode field 1280. Its bit is
  read and written at that field's own place among the second block's
  entries, taken from the file's field map rather than assumed from the
  `Fixed2Meta` item size, so a reordered field map no longer opens manual
  tasks as automatic.
- Calendar recurrence ends: an exception's choice between "End
  after" a number of occurrences and "End by" a date is read from its
  calendar record and written back, and MSPDI's `EnteredByOccurrences` is
  carried rather than guessed from whether the exception has pattern words.
  An everyday recurrence, which Project stores as type 1 with no pattern
  words, keeps its occurrence count and its recurrence marker, so working
  time stops at the chosen end. The old-layout `WeekDay` copies of a
  recurrence's other occurrence dates are no longer read as extra plain
  exceptions. Checked against the Project-saved
  `calendar-recurring-exceptions-project2013` `.mpp` and `.mspdi.xml` pair
  and the plain exceptions in `mpp14exceptions.mpp`.

## 0.13.1

### Fixed

- Project XML calendars keep a day only the old WeekDay layout has: a legacy exception is left out only when a modern exception starts on the same day (0.13.0 dropped them all when any modern one was there).

## 0.13.0

### Added

- MPX files, the text format Microsoft Project 98 and earlier exported and
  that many tools still write, are read into the same `Project` model:
  `MPX.project(from:)` reads the file creation
  record's delimiter and code page (Windows-1252 by default, UTF-8 when
  marked), currency, default and date/time settings, base calendars with
  their hours and exceptions, the project header, and the resource and task
  table definitions, so a file's fields may come in any order. Resources
  keep their initials, max units, rates, cost per use, accrue-at and base
  calendar; tasks their outline, duration and units, start and finish,
  percent complete, constraint and date, priority, milestone, fixed cost,
  notes and WBS; predecessors their type and lag ("3FS+2d"); assignments
  their units and work. Dates follow the plan's date order and separator and
  numbers its decimal separator, and the plan is scheduled after reading as
  an opened plan is.
- Display on Timeline: which tasks a plan's timeline shows. Project
  keeps it with the Gantt view's own timeline data rather than in the task's
  record; `ProjectTask.displayOnTimeline` is read from and written back to that
  data in MPP14, and is carried as MSPDI's `DisplayOnTimeline`. Checked against
  the view data in `Corpus/mpp14timephasedsegmentsmanualoffsets.mpp` and with a
  save-and-read-back of a task put on and taken off the timeline.
- Resource kinds and availability: a resource's type (`work`,
  `material` or `cost`) and a material resource's Material Label are read and
  written in MPP14 and MSPDI. `Resource.availability` holds Project's
  availability table — Available From, Available To and Units — with the gaps
  between rows kept; `ResourceLoad` counts each day's capacity at the units
  the table gives it, so a part-time period or an unavailable day shows in
  peak load and overallocation. Checked against
  `Corpus/mpp14availability.mpp` (its three periods and the zero-unit gap
  rows in field 276) and `Corpus/mpp14resource.mpp` (Concrete, material,
  label "ton"), and with Project files made through COM that differ in one
  setting.
- Calendar patterns: a calendar exception can repeat as Project's
  daily, weekly, monthly or yearly pattern inside its date range
  (`CalendarException.recurrence`, `CalendarRecurrence`), and a calendar can
  carry named work weeks with their own date range and week
  (`ProjectCalendar.workWeeks`, `CalendarWorkWeek`). MPP14 reads and writes the
  pattern words in the calendar blob and the work-week records after its
  exceptions; MSPDI reads and writes the matching `Exception` fields and
  `WorkWeeks`. Working-time arithmetic expands both into the days they cover,
  with an exception still winning inside a work week. Checked against the
  Project-saved `calendar-recurring-exceptions-project2013` `.mpp` and MSPDI
  files in MPXJ's corpus.

## 0.12.0

### Added

- Shared resource pools: a sharer plan's link to its
  pool — the pool's path and whether the pool or the sharer takes precedence —
  is read and written from MPP14 (`Project.sharingLink`, `SharingLink`).
  `Project.sharingResources(from:precedence:)` matches a sharer's resources to
  the pool's by name, moves the sharer's assignments onto the pool's resource
  ids and settles a resource both define by the chosen precedence, and
  `Project.poolLoad(sharers:)` adds every sharer's work against each pool
  resource, so over-allocation across plans shows.
- MSPDI writes the sharing link in MPPKit's own `SharingLink` element. Project
  XML has no element for a resource pool, so Project ignores it; the link is
  kept when MPPKit writes and reads its own XML, and lives in the `.mpp`
  otherwise.
- Reading Project 2007 (MPP12) and Project 2000–2003 (MPP9) files through the
  same `MPP14File` entry point (#29): the dialect is
  chosen from the project storage, and tasks, resources, assignments,
  calendars, links and the project's properties come into the same model.
  MPP12's fixed blocks and field maps follow MPP14's; MPP9 numbers its var-data
  fields on its own. Baselines, outline-code definitions and some of MPP9's
  per-day calendar edits are not read yet, and writing stays MPP14. Checked
  against the MPP12/MPP9 files and their MPP14 equivalents in `Corpus/`.
- Subprojects and links between projects (#28, #29):
  `ProjectTask.subproject` holds an inserted subproject's file, read-only and
  linked flags, and for an external task its ID and unique ID in the other
  plan, with Project's unique-ID offset kept for expanding it. MPP14 reads and
  writes these through `Props`' subproject directory and the task's external
  and read-only bits; MSPDI reads and writes the `IsSubproject`,
  `IsSubprojectReadOnly`, `SubprojectName`, `ExternalTask`,
  `ExternalTaskProject`, `CrossProject` and `CrossProjectName` elements.
  `Project.expandingSubprojects(loader:)` puts each linked subproject's tasks
  and links under its insertion task with Project's UID remapping for viewing
  and scheduling. Checked on MPXJ's `mpp14subproject.mpp` and with a master,
  two subprojects and a cross-project link built in Project through COM.
- Recurring tasks (#28): `ProjectTask.recurrence` reads
  Project's own pattern from an `.mpp` (the 76-byte recurring data, checked
  byte for byte against the plan Project saved in `Corpus/mpp14recurring.mpp`)
  and from MSPDI's `RecurringData` element, and writes it back unchanged.
  `Project.addRecurringTask(name:duration:pattern:)` makes the summary and its
  occurrences, and `Project.setRecurrence(_:of:)` edits the pattern and
  regenerates them as Project does: a non-working nominal day moves to the
  next working moment while its start-no-earlier-than stays on the nominal
  day, and the daily working-days-only form counts working days on the
  project calendar. `RecurringTaskTests` checks every pattern against the
  Project-saved plan.
- Resource calendars in every calculation, as Project uses them:
  a task's work is laid out on its resources' calendars,
  within its own calendar where it has one, so leave and part-time weeks move
  the finish while the duration stays. A task's "Scheduling ignores resource
  calendars" flag is read and written and makes it follow its own calendar,
  and resource load and levelling count each assignment's work against the
  resource's working time that day. A fixed-duration task's span is counted in
  its own calendar, so a resource's leave changes when its work is done, not
  the task's finish. Tests in `Tests/MPP14Tests/ResourceCalendarTests.swift`
  and, against Project's own plans,
  `Tests/MPP14Tests/ResourceCalendarOracleTests.swift`.

### Fixed

- Constraints on a summary task follow Project: a Start No Earlier Than moves
  every task under it, and a Finish No Later Than caps their late dates (the
  overlap shows as negative slack) without moving their early dates. Project
  rejects the other constraint types on a summary, so only those two apply.
  Must Start On and Must Finish On now hold their exact date against a link,
  as the No Later Than constraints do, and with "Tasks will always honor
  their constraint dates" off the links win.
  `Project.constraintConflicts` gives each conflict's task, constraint and the
  date the links wanted, for the apps to warn with.

## 0.11.0

### Added

- Resource levelling, as Project's Level Resources does it (#28):
  `Project.levelResources(options:)` resolves over-allocations in
  ID Only, Standard or Priority Standard order, within available slack, over a
  date range, for committed or proposed bookings, and leaves priority 1000 and
  resources that cannot level alone. It writes the tasks' elapsed-day delays
  and preleveled dates as Project does, and `Project.clearLeveling()` puts
  every delay back to 0. Checked against the plans Project saved in
  `Tests/Files/Levelling`; splitting an assignment whose units are above its
  resource's Max Units is not created yet.
- Custom field formulas, evaluated as Project evaluates them:
  `Formula` parses and evaluates the formula language for a task or a
  resource — field references and renamed fields, string, number and date
  literals, every operator with Project's precedence, and the documented
  functions, including `Format`, the date functions, and the working-time
  `ProjDateAdd`, `ProjDateSub`, `ProjDateDiff`, `ProjDurConv` and
  `ProjDurValue`. Durations are minutes, an empty date
  shows "NA" and a failed expression gives "#ERROR". `Project.formulaValues`
  evaluates a formula for every task with summary roll-ups (`FormulaSummary`:
  Sum, Max, Min, Average and Count All, which counts every task under the
  summary as Project does), and `FormulaIndicator` tests a value against
  Project's graphical-indicator criteria, giving the first matching id.
  Reading and writing a formula in the file comes later; tests in
  `Tests/MPP14Tests/FormulaTests.swift` and the Project-saved plans in
  `Tests/Files/Formulas`, checked by `FormulaLabTests`.
- Resource levelling fields, read and written, checked against a plan
  Project levelled (`Tests/Files/Leveling.mpp`):
  - `ProjectTask.levelingDelay` (minutes) with `levelingDelayUnits` (`d` or
    `ed`), `levelingCanSplit` and `levelAssignments` (both on by default), and
    `preleveledStart` / `preleveledFinish`;
  - `Assignment.levelingDelay` (minutes);
  - `Resource.canLevel` (on by default) and `Resource.bookingType`
    (committed by default, proposed);
  - `Project.levelFrom` and `Project.levelTo`, the plan's levelling window.
- Free slack (`Project.freeFloatMinutes`, `freeFloats` and `freeSlack`),
  computed as Project computes it: how far a task can slip before delaying a
  successor's early start, or, with no successor, the project finish.
- A task's Active flag (`ProjectTask.active`), read and written. The
  scheduler follows it as Project does: an inactive task keeps its dates but
  passes its links on as if it took no time, and doesn't widen its summary or
  hold the project's finish.
- A task's early dates (`ProjectTask.earlyStart` and `earlyFinish`) are read
  and written, so total and free slack are measured against the dates the
  network gives rather than the dates a "no later than" constraint holds the
  task at.
- Microsoft Project XML (`MSPDI`) reads and writes the plan options and the
  scheduling and levelling fields the `.mpp` reader and writer already do:
  the `Project` scheduling options and every `ProjectOptions` value (a nil
  value stays unwritten, and an absent element reads as nil), a task's
  Active, early dates and levelling fields, a resource's can-level and
  booking type, and an assignment's levelling delay.
- Costs for every kind of resource, as Project calculates them: overtime work
  at the overtime rate in force, a material resource's units consumed at its
  rate plus cost per use (a variable rate each day, or a fixed amount once), a
  cost resource's own amount, remaining cost on assignments, tasks and
  resources, and a resource's total cost. `Assignment.overtimeWork` is read
  from the file (a changed value is not written yet), and setters change a
  resource's type, max units, table A rates, cost per use and accrual, and a
  task's fixed cost and accrual (`CostCalculationTests`).
- A task's two earned value inputs, read and written: its earned
  value method (`ProjectTask.earnedValueMethod`, `nil` for the plan's
  default) and its Physical % Complete (`ProjectTask.physicalPercentComplete`,
  a whole percent, `nil` until set).
- Earned value as Project calculates it: `EarnedValue` holds BCWS,
  BCWP, ACWP, SV, CV, SV %, CV %, CPI, SPI, EAC, VAC, TCPI and BAC, and
  `Project.earnedValue` gives them for a task (a summary rolled up from its
  children), an assignment and the whole plan, at the status date and against
  the plan's earned value baseline and each task's method.
- Resource load as Project computes it: `Project.dailyLoad(of:)` and
  `weeklyWork(of:)` (work in minutes, with the units carried at the busiest
  moment), `loadSpans(of:)`, `peakUnits(of:)` and
  `overAllocatedPeriods(of:)`. An assignment's work is spread over its working
  days on its resource's calendar (and its task's calendar where it has one),
  flat where the model has no contour. A resource is overallocated when a
  day's work is more than Max Units allow in that day's working time (Day by
  Day, as Project checks); `peakLoad`, `isOverAllocated`,
  `overAllocatedTasks`, `allocationSummary` and `weeklyLoad` follow the same
  figures.

### Changed

- The scheduler follows a task's levelling delay, as Project does: the task
  starts that long after its links and constraints allow (elapsed delays
  round the clock), and the tasks before it gain no float from it.

### Fixed

- The scheduler gives Project's dates and slack for a task held against its
  links by a Start or Finish No Later Than (the overlap shows as negative slack
  on both tasks), a Start No Earlier Than on a summary (it moves the summary's
  children), and a manually scheduled summary (it keeps its own dates, which
  are now read too). Each was checked against plans Project saved for it.
- A fixed-units task keeps its work when its units change, so its duration
  follows; an effort-driven task keeps its work when a resource is added.

## 0.10.0

### Added

- Project's options for a plan are read and written:
  - `Project.multipleCriticalPaths` ("Calculate multiple critical paths"). The
    scheduler follows it: a task no link leads on from may finish no later
    than it does, so the end of every chain is critical, as in Project.
  - `Project.options` (`ProjectOptions`): schedule from start or finish, the
    first day of the week, the fiscal year, the currency's position and
    digits, the defaults for new tasks (task type, effort driven, estimated,
    manually scheduled), the units durations and work are entered in,
    autolink, the earned value method and baseline, how actual costs are
    calculated, and whether the project summary task shows. Nil keeps what
    the file has.
- `Tests/Files/Project-Options.mpp`: a plan Project for Microsoft 365 saved
  with every one of these options changed.

### Fixed

- "Tasks will always honor their constraint dates" and "Tasks are critical if
  slack is less than or equal to" are read from the file, so a plan with
  either changed in Project is scheduled and shows its critical path as in
  Project. Both are written too, and so is "Split in-progress tasks", which
  was read but not written.
- Changing one of those options recalculates the plan
  (`hasSameSchedulingInputs`).

## 0.9.0

### Added

- Password-protected plans (`MPP14Protection`), as Project's Save Options set
  them:
  - `state(of:)`: which of the protection password, the write reservation
    password and read-only recommended a file has, without a password;
  - `unlock(_:password:)`: the plain file, for `MPP14File` and as the writer's
    template. A wrong password throws `MPPError.wrongPassword`;
  - `checkWriteReservation(_:password:)`: whether a password is the write
    reservation password;
  - `protect(_:_:)`: puts any of the three on a plain file, replacing what it
    had. The write reservation can be kept, set or removed. Passwords are up
    to 31 characters, Project's own limit.
- `MPPError.passwordProtected`: `MPP14File` refuses a file with a protection
  password instead of failing on its encrypted streams.
- `mppdump protection`, `unlock` and `protect`.
- `OLEPropertySet.updatingInt32`.
- `Tests/Files/Protected-Plan.mpp`: a small plan Project for Microsoft 365 saved
  with the protection password `pass` and the write reservation password
  `write`.

## 0.8.2

### Added

- `Project.dropStrayAssignments()`: drops assignments to a task or resource
  the plan doesn't have.
- `Project.weeklyLoad(of:limit:firstWeekday:)`: the day weeks start on
  (Foundation's 1 Sunday, 2 Monday). The default stays Monday (ISO 8601).

### Fixed

- `MPP14File.readProject()` dropped assignments to a task that is gone but kept
  those to a resource it leaves out (one with no name, which Project allows),
  and `MPP14Writer.build` refused the plan with "assignment references unknown
  resource". Now both go, as `MSPDI` does.

## 0.8.1

### Fixed

- `Project.datePastLimit()` (and so `MPP14Writer.build`) no longer looks up
  every assignment's task and sorts every task's custom dates and baselines
  when nothing is past the limit: names are made only for the refusal. It ran
  tasks × assignments work on every save.

## 0.8.0

### Added

- `DatePastLimit`, `Project.lastDate` (31 December 2149, the last date
  Microsoft Project takes), `Project.datePastLimit()` and
  `Project.trimCalendarsToLastDate()`: see Fixed.

### Changed

- Microsoft Project XML (`MSPDI`) is read and written with plain Swift and
  FoundationEssentials only: its own XML reader instead of `XMLParser`, and
  its own date and number text instead of `DateFormatter` and
  `String(format:)`. It now builds for WebAssembly (WASI), so MPP Studio on
  the web exports and imports XML too. The text is the same as before
  (tests hold the dates to DateFormatter's from 1601 to 2400, the numbers to
  `%.2f`, and the tree to XMLParser's for 148 files Project 2002–2019 saved).
  The reader refuses what isn't well-formed XML and never resolves an entity
  or a DTD; a very deep file can't exhaust the stack.

### Fixed

- A plan with a date after 31 December 2149, the last date Microsoft Project
  takes, is refused in words (`DatePastLimit`, which names the date and what
  holds it) by the XML reader and by `MPP14Writer`. The `.mpp` file's day
  numbers end in mid-2163, so such a plan was saved without any tasks, and
  past about 2392 its minutes overflowed 32 bits and stopped the WebAssembly
  build. Calendar exceptions past the limit (a holiday "to 2999" from another
  tool) are ended there instead.
- Notes Project writes as CDATA are read. `XMLParser`'s CDATA was dropped,
  so a task's notes from Project's XML came in empty.
- Project XML dates after 2038 read and write where `Int` is 32 bits.
  `MSPDI` worked a date out as `Int` seconds since 1970, past 2³¹ after
  2038-01-19 03:14:07, so the WebAssembly build stopped on the first such
  date. The seconds stay a `Double` now, and writing holds a date to years 1
  to 9999.
- A file's numbers past 2³¹ (Project's 0xFFFFFFFF "no record", or damage)
  don't stop the reader where `Int` is 32 bits: they're held to `Int`'s range
  instead of trapping.
- A compound file whose byte-order mark isn't 0xFFFE is read, as olefile
  reads it. Compound files are always little-endian; a bad sector shift or
  bad tables still fail.

## 0.6.2

### Changed

- `Project.peakLoad(of:)` is the most a resource is booked at any one time:
  the units of every assignment whose task is under way then, added up. It
  was the busiest week's average, which let someone at 300% on a three-day
  task pass for a resource with Max Units 200%. `isOverAllocated(_:)` and
  `allocationSummary()` follow it. `weeklyLoad(of:)` is unchanged.

### Added

- `Project.overAllocatedTasks(of:)` and `overAllocatedTasks()`: the tasks
  under way while a resource is booked beyond its Max Units.

## 0.6.1

### Fixed

- A malformed file fails with an error instead of hanging or crashing the
  app that opens it. The container: the DIFAT chain may not loop and its count
  isn't trusted, a stream can't be larger than the file, storages nest at
  most 64 deep, the streams together may not ask for more than a few times
  the file (many entries can name one chain), the mini sector shift must be 6
  and the cutoff 4096, files over 1 GB are refused, and sector ids past 2³¹
  no longer trap where `Int` is 32 bits (WebAssembly).
- The reader and the model: zlib output is bounded (`Zlib.decompress(_:limit:)`,
  64 MB unless said), a calendar's exceptions cover at most 400,000 days
  together, `\ansicpg` past `UInt32.max` is ignored, numbers read from the file
  are finite and within ±10¹⁵ (`Double.fromFile`), and durations, lags and
  percentages become whole numbers through one helper that can't trap
  (`Int.clamped`).
- `MalformedFileTests` makes damaged files byte by byte (no real file needed)
  and wants each to fail within a second.

## 0.6.0

### Breaking change

`Baseline.cost` is now in currency units, as `ProjectTask.cost`,
`Assignment.cost`, `Resource.cost`, `fixedCost` and the pay rates already are.
Before, it held hundredths, as the file stores them. Code that read or set
`Baseline.cost` must stop dividing or multiplying by 100. The reader and the
writer convert, and an unchanged baseline still keeps Project's own bytes.

### Added

- Costs: standard and overtime rates, cost per use, cost rate tables A to E
  with their dates, fixed cost and its accrual, and the costs Project
  calculated are read, and worked out again on save where something they depend
  on changed (#27).
- Split tasks are read with their gaps (`ProjectTask.splits`), keep them when
  edited, and the gaps move with the task (#26).
- Set Baseline copies cost, and an assignment's work as the file holds it.
  `setBaseline`, `keepPlan`, `saveNewBaseline` and `updateBaseline` take the
  plan as it was read (`keepingFrom:`, default `nil`) (#28).

### Fixed

- Scheduler: a lag runs in the successor's calendar on the backward pass too
  (#24); a started task's remaining part moves after a predecessor that moves
  later (#40).
- Writer: a save with no edits keeps each assignment's work (#30); a start a
  link produces is not pinned with Start No Earlier Than (#31); a summary's
  % complete is its bottom tasks' by duration (#37); manually scheduled tasks
  in older files keep their mode, dates and duration (#38).
- Calendars: found by uid, not name (#29); a project calendar other than
  Standard keeps its own row (#33); resources keep their own calendars, and
  unchanged base calendars keep their bytes (#36).
- Reader: spare FixedMeta items keep the item size, and late dates are read as
  Project writes them (#25).
- Custom properties: new values take values' ids (#20), and text outside the
  section's code page is kept (#23). Outline code values are named by their
  uid (#22). A task added after tasks deleted in Project is saved (#21).
