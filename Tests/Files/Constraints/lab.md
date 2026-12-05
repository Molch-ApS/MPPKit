# Lab: constraints as Project schedules them (#685, roadmap #1146)

`lab.ps1` makes Microsoft Project (Project for Microsoft 365 in the Windows
lab, driven through its COM automation) the oracle for constraints on tasks and
summaries. Run it after `lib.ps1`, which starts Project as `$app`; the
transcript lands in `C:\lab\out.txt` and each plan in
`C:\lab\out\constraints\<name>-on.mpp` and `<name>-off.mpp`. Set `$Only` to
pick scenarios:

```powershell
"`$Only = 'snlt-link'" | cat lib.ps1 - lab.ps1 > job.ps1
```

Every scenario builds a small automatic plan (480 minutes to the day, project
start Monday 4 Jan 2027, Standard calendar), lets Project calculate, saves it
with "Tasks will always honor their constraint dates" on (Project's default),
turns that option off, calculates and saves again, and prints the same fields
both times:

- per task: `ID | Name | Start | Finish | TotalSlack | ConstraintType |
  ConstraintDate` (`Summary` is added for a summary row).

Dates are `yyyy-MM-ddTHH:mm`; slack is minutes. Constraint types are Project's
numbers: 2 Must Start On, 3 Must Finish On, 4 Start No Earlier Than, 5 Start No
Later Than, 6 Finish No Earlier Than, 7 Finish No Later Than.

The values `ConstraintTests` compares with, and the lab confirmed for this run,
are below. This run could not turn the option off (see the first note), so the
`-off` plans and printed blocks repeat the `-on` result; the Honour off column
is what the fixed lab will produce next time.

| Name | Sets up | Honour on | Honour off |
|---|---|---|---|
| `snlt-link` | A (5d) then B (2d) with Start No Later Than Wednesday 6 Jan 08:00. | B starts Wednesday 6 Jan 08:00 and finishes Thursday 7 Jan 17:00; A and B each show -1440 minutes of slack. B keeps `SNLT` and its date. | The link wins: B starts Monday 11 Jan 08:00 and finishes Tuesday 12 Jan 17:00; both tasks have 0 slack. |
| `fnlt-link` | The same tasks with Finish No Later Than Thursday 7 Jan 17:00. | B starts Wednesday 6 Jan 08:00 and finishes Thursday 7 Jan 17:00; A and B each show -1440 minutes. B keeps `FNLT` and its date. | B finishes Tuesday 12 Jan 17:00; both tasks have 0 slack. |
| `mso-link` | The same tasks with Must Start On Wednesday 6 Jan 08:00. | B starts Wednesday 6 Jan 08:00 and finishes Thursday 7 Jan 17:00; A and B each show -1440 minutes. B keeps `MSO` and its date. | The link wins: B starts Monday 11 Jan 08:00; both tasks have 0 slack. |
| `mfo-link` | The same tasks with Must Finish On Thursday 7 Jan 17:00. | B starts Wednesday 6 Jan 08:00 and finishes Thursday 7 Jan 17:00; A and B each show -1440 minutes. B keeps `MFO` and its date. | B finishes Tuesday 12 Jan 17:00; both tasks have 0 slack. |
| `summary-snet` | Summary S over A (2d) then B (3d), with Start No Earlier Than Monday 11 Jan 08:00 on S. | A starts Monday 11 Jan 08:00 and finishes Tuesday 12 Jan 17:00; B starts Wednesday 13 Jan 08:00 and finishes Friday 15 Jan 17:00; S spans Monday 11 Jan 08:00 to Friday 15 Jan 17:00. | The same: a no-earlier constraint is not a conflict with the links. |
| `summary-fnlt` | The same summary with Finish No Later Than Wednesday 6 Jan 17:00. | A stays Monday 4 Jan 08:00 to Tuesday 5 Jan 17:00. B stays Wednesday 6 Jan 08:00 to Friday 8 Jan 17:00, but its late dates are capped at Wednesday 6 Jan, so A and B each show -960 minutes; S spans Monday 4 Jan to Friday 8 Jan and shows -960. Project does not keep the constraint on the summary in the saved plan, only its effect in the late dates. | The link gives the late dates: all tasks have 0 slack. |

## Notes and uncertainties

- The option is Project's "Tasks will always honor their constraint dates". It
  is `Project.HonorConstraints`, not an `Application` property: the earlier lab
  tried `Application.HonorConstraints` and `TasksWillAlwaysHonorConstraintDates`
  and both raised `DISP_E_UNKNOWNNAME`, so the on/off pair was really on/on.
  `SetHonor` now sets the plan's own property first (and falls back to the old
  `Application` names and prints a note if none takes it).
- Project allows only Start No Earlier Than and Finish No Later Than on a
  summary task. Start No Later Than and Finish No Earlier Than on a summary
  raise `Invalid constraint`; those two scenarios were removed from the lab and
  MPPKit no longer treats them as summary constraints.
- Project accepts a summary Finish No Later Than, caps the children's late
  dates (negative slack), but leaves their early dates alone and does not write
  the constraint back to the `.mpp`. This is why the `-on` plan has no
  `FNLT` on S; the late dates and the printed slack are the record of it.
- `Task.ConstraintType` and `Task.ConstraintDate` are Project's own task
  properties and are read/written directly; no field-name indirection is used
  for them.
- Project shows a constraint that a link pushes apart as negative Total Slack;
  it does not write a separate "conflict" field. MPPKit's
  `Project.constraintConflicts` is the app-facing form of that: the task, its
  constraint and the start (Start No Later Than, Must Start On) or finish
  (Finish No Later Than, Must Finish On) the links alone wanted.
- The transcript in `C:\lab\out.txt` is what `ConstraintTests` compares with;
  the plans here are the ones the tests read.
