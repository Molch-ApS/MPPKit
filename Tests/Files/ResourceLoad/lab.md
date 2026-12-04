# Resource load lab — issue #685

`lab.ps1` builds the plans for the new resource-load work in the Windows lab and
prints Microsoft Project's own answers: per resource `Overallocated`, `PeakUnits`
and `Work`; per assignment `Start`, `Finish`, `Units` and `Work`; and the
resource's daily work for the plan's first two weeks
(`pjResourceTimescaledWork`, `pjTimescaleDays`). All work values are minutes,
dates are `yyyy-MM-ddTHH:mm`.

Run it after `lib.ps1` (which starts Project as `$app`), as the scheduler lab
does:

```powershell
"`$Only = 'overlap'" | cat lib.ps1 - lab.ps1 > job.ps1
```

The saved plans go to `C:\lab\out\load\<name>.mpp`. They should be copied to
`Tests/Files/` and read by a new oracle test (or by these tests through a
fixture), which checks the same figures `lab.ps1` prints.

The transcript in `project-results.txt` is from the run that produced the
`.mpp` files next to this file. It records the fallbacks each scenario had to
take, including the every-Wednesday day off and the 24 Hours task calendar,
and the two scenarios that failed before the script was fixed (see "Run
results and script fixes" below).

The enum values used for `TimeScaleData` are the documented ones:
`Type = 25` is `pjResourceTimescaledWork`, `TimeScaleUnit = 5` is
`pjTimescaleDays`. `PeakUnits` and `MaxUnits` are in units (1.0 = 100%), and
timephased `Value` is minutes. Project's `Overallocated` is its day-by-day
check, not a comparison of summed units.

## What each scenario settles

### 1. `overlap`

Two 3-day tasks, both 100%, both starting at the project start on Monday
4 Jan 2027, both assigned to Ana.

Project should show `Overallocated = True`, `PeakUnits = 2`, 16 hours of work
on each of Monday 4, Tuesday 5 and Wednesday 6 (960 minutes a day against 480
available), and 8 hours (480 minutes) of daily work for each assignment.

Settles: overlapping 100% work is overallocated day by day, peak units add up,
and each day's work is the sum of both assignments.

Becomes: `testTwoOverlappingFullTimeTasksAreOverAllocated` (and confirms the
older `testTasksThatOverlapAddUp`), plus `testOverlapMatchesProject` for the
saved plan.

### 2. `part-max`

Ana has `MaxUnits = 0.5`. A 1-day task is assigned at 50%.

Project should show `Overallocated = False`, `PeakUnits = 0.5`, 4 hours
(240 minutes) of work, and 240 minutes on Monday 4.

Settles: full-up to a part-time maximum is not overallocated, and a 50%
assignment's day is 240 minutes.

Becomes: `testAPartTimeResourceBookedToItsMaximumIsNotOverAllocated`, plus
`testPartMaxMatchesProject` for the saved plan.

### 3. `day-off`

Ana is 100%. A 3-day task starts Monday 4 Jan, and Ana has Wednesday 6 Jan off
on her own calendar.

Project should show `Overallocated = False`, `PeakUnits = 1`, 24 hours of work,
and daily work of 480, 480, 0, 480 minutes on Monday, Tuesday, Wednesday and
Thursday; the task finishes Thursday 7 Jan at 17:00.

Settles: a resource-calendar day off inside a task is a zero in the series, not
work pushed into the other days, and the task's duration is still 3 days.

The single-day exception is made through `Calendar.Exceptions.Add`; if the lab's
Project build refuses that call the script falls back to every Wednesday off,
which still puts a day off inside the task. The transcript says which was used.
This run took the fallback: the saved plan has Wednesday non-working on Ana's
calendar, and the oracle checks the same 480, 480, 0, 480 days.

Becomes: `testAResourceDayOffInsideATaskHoldsNoWork`, plus
`testDayOffMatchesProject` for the saved fallback plan.

### 4. `task-calendar`

Ana is 100% on the Standard calendar. A 2-day task has a `Mornings` task
calendar, Monday–Friday 08:00–12:00 (made from Project's `24 Hours` calendar
and adjusted where the object model allows it).

When the morning calendar is made, Project should show `Overallocated = False`,
`PeakUnits = 1`, 16 hours of work, daily work of 240 minutes on Monday to
Thursday, and a finish of Thursday 7 Jan at 12:00.

This run's Project build refused the automation (`Calendars.Add` or its
working times came back null), so the saved plan has the documented fallback,
Project's built-in `24 Hours` task calendar. Ana's Standard calendar still
holds the task to two 8-hour days: `Overallocated = False`, `PeakUnits = 1`,
`Work = 960`, 480 minutes on Monday 4 and Tuesday 5, and a finish of Tuesday
5 Jan at 17:00. The oracle test checks that plan; the four-morning figure stays
covered by `testATaskCalendarNarrowsTheWorkDay` once a run makes the calendar.

Settles: a task calendar does not widen the resource's working day. With the
morning calendar, it narrows the day to four hours and a 2-day duration is
four mornings (16 hours at 4 hours a day).

If the calendar automation is refused, the fallback is the built-in `24 Hours`
task calendar with a Standard resource; that still settles that the task
calendar does not widen the resource's 8-hour day, but not the four-hour spread.
The transcript says which calendar was used.

Becomes: `testATaskCalendarNarrowsTheWorkDay` once the calendar is made, and
`testTaskCalendarMatchesProject` for this run's saved fallback plan.

### 5. `half-day`

Ana is 100%. A 240-minute (0.5-day) task starts Monday 4 Jan.

Project should show `Overallocated = False`, `PeakUnits = 1`, 4 hours of work,
and 240 minutes on Monday 4.

Settles: half a day is half a day's work, while the resource is still at 100%
for the part of the day it works — so the work-based flag is not the same as
peak units.

This run failed before saving a plan (see "Run results and script fixes"), so
the unit test uses the figures above; the next lab run adds the `.mpp`.

Becomes: `testAHalfDayTaskIsHalfADaysWork`.

### 8. `half-day-pair`

Two 240-minute tasks, both 100%, both starting Monday 4 Jan, both assigned to
Ana. They overlap for the whole morning.

Project should show `PeakUnits = 2` but `Overallocated = False`: the two
4-hour pieces fill exactly the 8-hour day, so no day has more work than its
hours. Each assignment's work is 240 minutes and the resource's daily work on
Monday is 480.

Settles: this is why the flag follows work, not summed units. Two tasks can be
at 200% for a morning and still fit the day.

This run failed before saving a plan (see "Run results and script fixes"), so
the unit test uses the figures above; the next lab run adds the `.mpp`.

Becomes:
`testTwoHalfDayTasksInOneMorningFillTheDayWithoutOverAllocating`.

### 6. `weekend`

Ana is 100%. A 2-day task starts Thursday 7 Jan.

Project saved a start of Thursday 7 Jan at 08:00 and a finish of Friday 8 Jan
at 17:00: two working days, no weekend inside the task. `Overallocated =
False`, `PeakUnits = 1`, `Work = 960`, and the daily series is 480 minutes on
Thursday and Friday. The scenario as written does not reach Saturday.

Settles: a two-day task that starts on Thursday ends on Friday. The
Saturday/Sunday-zero case is `testWeekendDaysCarryNoWork`, whose unit-test plan
spans a weekend.

Becomes: `testWeekendPlanMatchesProject` for the saved plan, and
`testWeekendDaysCarryNoWork` for the weekend itself.

### 7. `peak-week`

Ana is 100%. Task A is 4 days at 50%, starting Monday 4 Jan. Task B is 3 days at
60%, starting Wednesday 6 Jan by a Start No Earlier Than. On a fixed-units task
Project keeps the work when the units change, so it saved A as eight days (32
hours) and B as five days (24 hours).

Project shows `Overallocated = True`, `PeakUnits = 1.1`, and `Work = 3360` for
Ana. The 50% and 60% assignments meet at 110% from Wednesday 6 to Friday 8 and
again on Monday 11 and Tuesday 12: 528 minutes on each of those days against
480 available. Monday and Tuesday the first week are 240 minutes, Monday and
Tuesday the second week are 528, and Wednesday 13 is 240. A is 4-13 Jan, B is
6-12 Jan; assignment work is 1920 and 1440 minutes.

Settles: the peak can fall in the middle of the week, not on its first day, and
the overallocated days are the ones where the work exceeds the day's hours.

Becomes: `testPeakWeekMatchesProject`, and `testPeakIsFoundAnywhereInTheWeek`
for the intended four- and three-day plan.

## Run results and script fixes

- `half-day` and `half-day-pair` FAILED with `InvalidCastException: Specified
  cast is not valid.` `Add` set `Task.Duration = $days * 480`; with a half-day
  `$days` the result is a `Double` such as `240.0`, which Project's `Duration`
  refuses. `Add` now casts the minutes to `[int]`, so both scenarios save a plan
  next time.
- `day-off`'s single-day exception was refused with `COMException: Must specify
  finish date or number of occurrences.` The two-date `Exceptions.Add` call did
  not bind the finish; it now passes the daily type (1) and one occurrence as
  well. This run used the every-Wednesday fallback, which the saved plan
  records.
- `task-calendar`'s `Mornings` calendar could not be made
  (`RuntimeException: You cannot call a method on a null-valued expression.`):
  either `Calendars.Add` returned nothing or the weekday had no working time.
  The function now fetches the calendar by name when `Add` returns nothing and
  checks the weekday and its working times before using them. This run used the
  24 Hours fallback, which the saved plan records.
- The `W` lines printed empty in `project-results.txt`: late-bound
  `GetProperty` on a `TimeScaleValue` returned null. `Daily` now reads `.Start`
  and `.Value` directly, so the next transcript carries the daily figures.

## Open points for the oracle

- `Resource.Overallocated`, `Resource.PeakUnits` and `Calendar.Exceptions` are
  read/written through late binding, so their casing is not checked by the
  compiler; the script asks for them with `G` so a missing one prints empty
  rather than stopping the scenario.
- The `Mornings` calendar and the single-day resource exception use the
  documented `Calendars`, `Weekdays`, `WorkingTimes` and `Exceptions`
  collections, but the exact `WorkingTime.Start`/`End` and exception `Working`
  members are the uncertain parts. Both are tried inside the scenario and have
  a fallback, and the transcript records which path was taken.
- Contours are not modelled by MPPKit, so every lab plan is flat. A contoured
  plan would have to be added only after the model reads contours.
