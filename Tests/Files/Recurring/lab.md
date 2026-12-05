# Lab: recurring-task oracle (#28, roadmap #1146)

`lab.ps1` makes Microsoft Project (Project for Microsoft 365 in the Windows
lab, driven through its COM automation) the oracle for recurring tasks, which
MPPKit reads and writes. Run it after `lib.ps1`, which starts Project as
`$app`; the transcript lands in `C:\lab\out.txt` and each plan in
`C:\lab\out\recurring\<name>.mpp`. Set `$Only` to pick scenarios:

```powershell
"`$Only = 'weekly-mon-wed-fri'" | cat lib.ps1 - lab.ps1 > job.ps1
```

Every scenario builds a small automatic plan (480 minutes to the day, project
start Monday 4 January 2027, default day 08:00–17:00, Standard calendar), calls
`Application.RecurringTaskInsert` with the pattern it names, calculates, saves
the plan, and prints one line per task:

```
t: ID | Name | OutlineLevel | Start | Finish | Duration | Recurring | Summary |
ConstraintType | ConstraintDate | Priority
```

Dates are `yyyy-MM-ddTHH:mm`, duration is minutes. The recurring summary has
`Recurring = True` and `Summary = True`; its occurrences sit one outline level
below it, carry priority 1000, and a start-no-earlier-than on their *nominal*
date. An absolute monthly or yearly nominal that is a non-working day moves the
occurrence's start to the next working moment but leaves the constraint on the
nominal day. A working-days-only daily pattern has no non-working nominal: the
weekend before the first occurrence is skipped, so the first constraint is the
Monday, as Project's own `mpp14recurring.mpp` shows (a Sunday 15 June start has
its first constraint on Monday 16 June).

## The last run

The last run timed out before any scenario printed. The transcript in
`project-results.txt` holds only `TIMEOUT`, and no plan was saved.

`Application.RecurringTaskInsert` has no COM arguments: it opens the modal
Recurring Task Information dialog. The script used to pass the dialog's fields
as named arguments, which the object model does not know
(`DISP_E_UNKNOWNNAME`), and then fell back to opening the dialog. In an
unattended run that dialog never closes, so the whole script waited for ever.
`lab.ps1` now refuses the dialog and fails the scenario with the pattern to
enter, unless `$Dialog = $true` is set for a run with an operator. The projects
are also closed after each scenario, so one failure cannot leave a dialog in
front of the next one.

To collect the plans, run interactively with an operator:

```powershell
"`$Dialog = `$true`n`$Only = 'weekly-mon-wed-fri'" | cat lib.ps1 - lab.ps1 > job.ps1
```

and complete each dialog with the values the failure note prints. A plan the
lab did not save makes its test a skip with the reason, never a pass.

## Scenarios

| Name | Pattern | What to compare |
|---|---|---|
| `daily-every-day` | Daily, every 1 day, 3 occurrences from Mon 4 Jan 2027 | Three daily occurrences; summary span and duration. |
| `daily-every-other-workday` | Daily, every 2 working days, 3 occurrences, start Sat 2 Jan | Project skips the weekend: Mon 4, Wed 6, Fri 8 Jan. The first constraint is Mon 4, the first working nominal, not the Saturday start. |
| `weekly-mon-wed-fri` | Weekly, every 1 week, Monday/Wednesday/Friday, 3 occurrences, start Sat 2 Jan | Mon 4, Wed 6, Fri 8 Jan. Weekly days are Project's Sunday=1 … Saturday=64 mask (42 here). |
| `monthly-15th` | Monthly, day 15, every 1 month, 3 occurrences from 15 Jan | 15 Jan, 15 Feb, 15 Mar; a non-working 15th shifts its start but not its constraint. |
| `monthly-third-monday` | Monthly relative, third Monday, every 1 month, 3 occurrences from 18 Jan | 18 Jan, 15 Feb, 15 Mar; the absolute day is not used. |
| `yearly-15-june` | Yearly absolute, 15 June, 3 occurrences from 15 June 2027 | 15 June 2027, 2028, 2029. |
| `yearly-third-monday-june` | Yearly relative, third Monday of June, 3 occurrences from 15 June 2027 | 21 June 2027, 19 June 2028, 18 June 2029. |

## What MPPKit should read

`RecurringTaskTests` reads the Project-saved
`Corpus/mpp14recurring.mpp` (fetched by `Tools/ci/fetch-corpus.sh`) and checks
the same fields: frequency, interval, weekly days, absolute day or relative
ordinal/weekday/month, start, end or count, working-days-only, and the
occurrence duration and units. It also regenerates the occurrences and checks
the summary and every occurrence's start, finish, constraint, priority and
duration against Project's own.

`RecurringProjectTests` reads a plan from this folder by the scenario name,
compares every printed row with the plan MPPKit reads, and regenerates the
pattern with `Project.addRecurringTask` to compare that answer too.

To inspect a lab file by hand:

```sh
swift run mppdump tasks C:\lab\out\recurring\weekly-mon-wed-fri.mpp
swift run mppdump json  C:\lab\out\recurring\weekly-mon-wed-fri.mpp
```

The first shows the summary and its children in outline order. Saving the file
again through `MPP14Writer` must keep the 76-byte pattern exactly as Project
wrote it (`KeepTests.testRecurringTasksKeepTheirPattern`), and an edited pattern
must regenerate the same dates Project shows.

## Notes and uncertainties

- `RecurrenceType` is 1 daily, 4 weekly, 8 monthly, 16 yearly, as Project's
  own recurring data uses. `MonthlyType` is 1 for a day of the month, 2 for a
  relative weekday. `WeeklyDays` is the Sunday=1 … Saturday=64 mask.
- The corpus plan is MPXJ's `mpp14recurring.mpp`, which Project saved with
  daily, weekly, monthly and yearly patterns, absolute and relative. It is the
  reference for the reader; the lab is the reference for the plan's 2027
  dates and for a fresh Project run of the same patterns.
