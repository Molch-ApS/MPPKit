# Lab: resource levelling oracle (#28, roadmap #1146 phase 1)

`lab-levelling.ps1` makes Microsoft Project (Project for Microsoft 365 in the
Windows lab, driven through its COM automation) the oracle for resource
levelling, which MPPKit will build next. Run it after `lib.ps1`, which starts
Project as `$app`; the transcript lands in `C:\lab\out.txt` and each plan in
`C:\lab\out\level\<name>-*.mpp`. Set `$Only` to pick scenarios:

```powershell
"`$Only = 'two-parallel'" | cat lib.ps1 - lab-levelling.ps1 > job.ps1
```

Every scenario builds a small automatic plan (480 minutes to the day, project
start Monday 4 Jan 2027, Standard calendar, resources at the Max Units given),
lets Project calculate, saves `<name>-a.mpp` before levelling, sets the options
it needs, runs `LevelNow($true)`, saves the result, and prints the same fields
before and after:

- per task: `ID | Name | Start | Finish | Duration | LevelingDelay (minutes and
  its format) | Priority | LevelingCanSplit | TotalSlack | FreeSlack`
  (`Summary` is added for a summary row).
- per assignment: `TaskID | Resource | Start | Finish | Work | Units |
  LevelingDelay`.
- per resource: `Name | Overallocated | PeakUnits`.

Dates are `yyyy-MM-ddTHH:mm`; durations, work, delay and slack are minutes.
Project records levelling delays in elapsed-day minutes (`ed`, MPPKit's
`levelingDelayUnits`), so a delay of three working days across a weekend can be
a larger number of minutes than three 480-minute days.

The options are Project's documented Application properties (`LevelingOrder`,
`LevelWithinSlack`, `LevelIndividualAssignments`, `LevelingCanSplit`,
`LevelingAdjustDates`, `LevelProposedBookings`, `LevelManuallyScheduled`,
`LevelFreeformTasks`, `LevelPeriodBasis`, plus the range controls
`LevelEntireProject`, `LevelFromDate`, `LevelToDate`). If a property is not
there, the same choice is tried through `Application.LevelingOptions`; if that
also fails, the scenario prints a note. The defaults are put back before every
plan, so a scenario does not inherit another's settings.

## Scenarios

| Name | Sets up | Settles for MPPKit | Fields to compare before and after |
|---|---|---|---|
| `two-parallel` | Ana 100% on A (3d) and B (2d), no links; Project's default (Standard) order. Files `-a`/`-b`. | Which of two clashing tasks Standard order delays and exactly how far, including the elapsed-day delay format. | Task Start/Finish/Duration/LevelingDelay/TotalSlack/FreeSlack; Ana Overallocated/PeakUnits; assignment Start/Finish. |
| `order-id` | Five tasks A (1d) to E (5d) on Ana, no links; `LevelingOrder` ID Only (0). Files `-a`/`-b`. | ID order levels strictly by ID, so later IDs take the delays. | LevelingDelay per task (its sequence), Start/Finish, TotalSlack. |
| `order-standard` | The same five, B after A and D after C, giving different total slack; `LevelingOrder` Standard (1). Files `-a`/`-b`. | Standard order prefers links and slack before plain ID, and shows which chain keeps its dates. | LevelingDelay, TotalSlack, FreeSlack, Start/Finish. |
| `order-priority` | The same five and links; priorities A 200, B 500, C 800, E 1000 (1000 is never levelled); `LevelingOrder` Priority (2). Files `-a`/`-b`. | Priority reorders levelling; 1000 is left alone even when Ana is over-allocated. | Priority, LevelingDelay, Start/Finish. |
| `within-slack` | A (4d) and B (2d) on Ana; B feeds C (1d, Ben), leaving B one day of slack; `LevelWithinSlack` on. Files `-a`/`-b`. | The delay is capped at available slack, so only one day of the two-day overlap is removed. | B LevelingDelay against TotalSlack/FreeSlack, Start/Finish; Ana Overallocated/PeakUnits. |
| `can-split` | A (5d) and B (2d, Start No Earlier Than day 3) on Ana, overlapping Wed-Thu; `LevelingCanSplit` on (`-split`) then off (`-nosplit`). | Whether Project splits the earlier task or delays the constrained one, and how a split is represented (span versus LevelingDelay). | Task and assignment Start/Finish/LevelingDelay; task LevelingCanSplit; Duration/span. |
| `individual-assignments` | X has Ana and Ben, Y has Ben; Ben is over-allocated. `LevelIndividualAssignments` on (`-on`) then off (`-off`). | On delays only Ben's assignment on X; off moves the whole task X, Ana included. | Per-assignment Start/Finish/Work/Units/LevelingDelay; task Start/Finish/LevelingDelay. |
| `half-time` | Ana Max Units 50%; A (4d) then B (4d) at 50% each (no over-allocation), then B at 100%. Files `-a`, `-b` (before levelling), `-c` (after). | Assignment units are held against Max Units: a 50% assignment fits, a 100% one does not; how levelling treats an assignment above Max Units. | Ana Overallocated/PeakUnits; assignment Units/Work; task Start/Finish/LevelingDelay. |
| `summary-and-milestone` | A (3d) and B (2d) overlap on Ana under summary S; a top-level milestone M also has Ana. Files `-a`/`-b`. | Summary roll-up under levelling, and a zero-duration milestone's assignment does not consume working time. | S/A/B/M Start/Finish/Duration/LevelingDelay; summary flag; M assignment Work/Units. |
| `clear` | A (3d) + B (2d) on Ana; level, then `ClearLeveling`. Files `-a`/`-b`/`-c`. | Clearing removes every task delay and restores the dates from before levelling. | All tasks' LevelingDelay (must be 0), Start/Finish before/after clear. |
| `day-basis` | Two 4h tasks in the same Monday morning; `LevelPeriodBasis` Day by Day (2) (`-day`) then Hour by Hour (1) (`-hour`). | Granularity changes the result: a whole-day delay versus moving the second task into the same afternoon. | Start/Finish, LevelingDelay for day-by-day and hour-by-hour. |
| `range` | Ana's overlap Mon-Tue is inside 4-5 Jan; Ben's overlap Thu-Fri is outside. `LevelEntireProject` off, `LevelFromDate`/`LevelToDate` set to 4-5 Jan. Files `-a`/`-b`. | Only the in-range overallocation is levelled; the out-of-range tasks keep their dates and zero delay. | A/B versus C/D Start/Finish/LevelingDelay; the printed out-of-range before/after lines. |

## Notes and uncertainties

- `ClearLeveling` is the task's name; `LevelingClear` is the other name Project
  versions use, so `ClearLev` tries `LevelingClear` first and falls back.
- Enum values used are Project's documented ones: level order ID Only 0,
  Standard 1, Priority 2; period basis Hour by Hour 1, Day by Day 2.
- The range scenario sets `LevelEntireProject = false` and the two date
  properties as `[datetime]` values, not regional strings; if a Project version
  lacks one, the note says so and the dump shows whether the full project was
  levelled instead.
- `Task.LevelingDelay` is printed in minutes; `Field` `Leveling Delay` supplies
  the formatted text (`ed`) where the version reports it. The assignment delay
  is printed in minutes because it has no task-level field.
- Project versions have used both names for some options; `SetOpt` tries the
  task's name and the older one (`LevelWithinSlack`/`LevelingDelayInSlack`,
  `LevelPeriodBasis`/`LevelingPeriodBasis`,
  `LevelManuallyScheduled`/`LevelManuallyScheduledTasks`) before
  `LevelingOptions`.
- The default options are restored in `NewPlan` before each scenario; a scenario
  that changes `LevelingCanSplit`, `LevelIndividualAssignments`,
  `LevelPeriodBasis` or the range therefore does not affect the next one.
  Automatic leveling is turned off there too, so `-a` is always before any
  levelling.
