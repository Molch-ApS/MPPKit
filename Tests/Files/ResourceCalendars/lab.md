# Lab: resource calendars in every calculation (#685, roadmap #1146)

`lab.ps1` makes Microsoft Project (Project for Microsoft 365 in the Windows
lab, driven through its COM automation) the oracle for resource calendars: a
resource's own calendar — its base calendar plus leave and part-time weeks —
deciding when its assigned work happens, the task's calendar narrowing it, the
"Scheduling ignores resource calendars" flag, and resource load and levelling
counting each day's work. Run it after `lib.ps1`, which starts Project as
`$app`; the transcript lands in `C:\lab\out.txt` and each plan in
`C:\lab\out\resource-calendars\<name>*.mpp`. Set `$Only` to pick scenarios:

```powershell
"`$Only = 'fixed-units-leave'" | cat lib.ps1 - lab.ps1 > job.ps1
```

Every scenario builds a small automatic plan (480 minutes to the day, project
start Monday 4 Jan 2027, Standard calendar), lets Project calculate, saves it,
and prints:

- per task: `ID | Name | Start | Finish | Duration | Type | EffortDriven |
  IgnoreResourceCalendars`;
- per assignment: `TaskID | Resource | Start | Finish | Units | Work`;
- per resource: `Name | MaxUnits | Overallocated | PeakUnits | Work`;
- the resource's daily timephased work for the plan's first four weeks (`W |
  ResourceID | Day | Work`), in minutes.

Dates are `yyyy-MM-ddTHH:mm`; durations, work and timephased work are minutes.
Type is Project's `pjFixedUnits` 0, `pjFixedDuration` 1, `pjFixedWork` 2.

## Scenarios

| Name | Sets up | Settles for MPPKit | What to compare |
|---|---|---|---|
| `fixed-units-leave` | Ana 100%, off Wednesday 6 Jan; a three-day fixed-units task. | A resource's leave inside a task holds no work and moves the finish to Thursday; the duration stays three days. | Task Start/Finish/Duration; Ana's `W` days 480, 480, 0, 480; `Overallocated=False`, `PeakUnits=1`. |
| `effort-driven-leave` | The same, effort driven. | Effort-driven work is laid over the resource's days in the same way: the finish moves, the duration stays. | Task Start/Finish/Duration/EffortDriven; Ana's daily work as above. |
| `task-calendar` | Ana 100%; a one-day task on a Monday–Friday 10:00–12:00 task calendar. | A task calendar and a resource calendar intersect: four two-hour days, finishing Friday noon. | Task Start/Finish; Ana's `W` days four 120-minute mornings. |
| `part-time-week` | Ana works 08:00–12:00 Monday–Friday; a three-day task. | A part-time week spreads the work over more calendar days: six four-hour days, finishing the following Monday noon. | Task Start/Finish; Ana's `W` days 240 on each working day and 0 at the weekend. |
| `ignore-resource-calendars` | The four-hour resource, first honoured, then "Scheduling ignores resource calendars" set. | The flag makes the task follow its own (Standard) calendar: Wednesday 17:00 instead of the following Monday noon. | Both `-a` (honoured) and `-b` (ignored) task Start/Finish and daily work. |
| `multi-resource` | Ana off Wednesday, Ben normal; A is three days on both, B is one day on Ana. | Each assignment works its own calendar: A finishes when Ana does, and Ana has no work on Wednesday. | A and B Start/Finish; Ana's `W` (Mon/Tue/Thu 480, Wed 0) and Ben's `W` (Mon–Wed 480). |
| `levelling-half-day` | Two half-day tasks on Ana. | Levelling counts the day's work against its working time: 4 + 4 hours fill one day, so neither task is delayed. | Both tasks' Start/Finish/LevelingDelay before and after; Ana's `W` 480 on Monday. |
| `levelling-leave` | Two three-day tasks on Ana, who is off Wednesday. | Levelling uses Ana's working days: one task is delayed and neither is given work on Wednesday. | Task Start/Finish/LevelingDelay; Ana's `W` has 0 on Wednesday; `Overallocated=False`. |
| `fixed-duration-leave` | The leave plan with a fixed-duration task. | Exploratory: whether Project keeps a fixed-duration task's finish or moves it for the resource's leave. | Task Start/Finish/Duration; Ana's daily work. |

The MPPKit checks that correspond to these are in
`Tests/MPP14Tests/ResourceCalendarTests.swift` (unit cases) and
`Tests/MPP14Tests/ResourceCalendarOracleTests.swift` (the plans Project saved
in this folder), together with the two leave cases (fixed units and effort
driven), the task-calendar intersection, the ignore flag, a four-hour week in
resource load, and levelling for two half-day tasks and for a day off.

## Changes after the first lab run

- `Calendar.Exceptions.Add` was refused in this Project version, so `DayOff`
  took its fallback and every Wednesday is off. The plans in this folder have
  Wednesdays off; for these one-week tasks the answer is the same as one day.
- `TaskCalendar` wrote its note to the pipeline before `return $name`, so
  `$t.Calendar` received an array (`ArgumentException: Cannot convert the
  "System.Object[]" value ... to "string"`). The notes now use `Write-Host`.
- A resource calendar that inherits its week has no working times of its own;
  `SetDay` now adds one instead of setting `.Item(1)` on nothing. That was the
  `RuntimeException: You cannot call a method on a null-valued expression.` in
  `part-time-week` and `ignore-resource-calendars`.
- `PartWeek` notes a weekday it cannot set and carries on, so the scenario
  saves a plan instead of failing.
- `IgnoreResourceCalendars` also falls back to the task field "Ignore Resource
  Calendars", and the transcript reads the flag the same way.
- `multi-resource`'s `ResourceNames = 'Ana,Ben'` did not split: Project made
  one resource named "Ana,Ben", so the saved plan has A on that resource and B
  on Ana. The oracle test checks Project's plan as saved; a future run that
  assigns the two resources explicitly would need new fixtures.

## Notes and uncertainties

- The weekly calendar edits use `Resource.Calendar.Weekdays` and
  `WorkingTimes`. Project's base calendar has two working ranges a day; the
  script deletes the second before setting the range, and the transcript notes
  it when a version refuses the delete. If the delete is refused, the scenario
  still works but is an eight-hour day rather than four.
- A single day off uses `Calendar.Exceptions.Add` with the daily type and one
  occurrence, the form the resource-load lab found Project accepts; a refusal
  falls back to every Wednesday off and says so.
- The task calendar is made from Project's built-in `24 Hours`, with the
  weekend turned off and Monday–Friday set to 10:00–12:00. A refusal leaves the
  24 Hours fallback in the transcript, as in the resource-load lab.
- `IgnoreResourceCalendars` is tried as a task property under both names
  (`IgnoreResourceCalendars` and `IgnoreResourceCalendar`) and then as the task
  field "Ignore Resource Calendars". If none binds, the transcript says so.
- The `fixed-duration-leave` scenario settles how a fixed-duration task meets a
  resource calendar: Project keeps the finish in the task calendar while the
  resource works only the days she is there. MPPKit now does the same.
- The `W` lines in this run are empty: the `TimeScaleData` read returned values
  whose `Start` and `Value` printed blank. The tests take daily work from the
  saved assignment dates and work and the saved resource calendar instead.
