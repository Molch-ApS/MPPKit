# Earned value lab (#1146)

`lab.ps1` builds each plan in Project for Microsoft 365 and saves it under
`C:\lab\out\ev\`. Every scenario uses automatic tasks, 480 minutes a day,
Standard calendar, project start Monday 4 January 2027, and a status date of
Friday 8 January 2027 17:00 (the end of day 5 of a 10-day task). The printed
values are Project's BCWS, BCWP, ACWP, SV, CV, CPI, SPI, EAC, VAC, TCPI and
BAC, for every task, the project summary, and the assignment where there is
one.

The saved plans, this script and `project-results.txt` live in
`Tests/Files/EarnedValue/`. `EarnedValueTests` reads each plan with MPPKit,
recomputes its earned value and compares every printed figure with the same
scenario in `project-results.txt`; it skips a scenario whose plan or figures
are not there. The hand-worked numbers in the tests stay as unit coverage until
Project's plans are committed.

The 4 December 2026 run failed for every scenario before saving, with
`COMException: Unknown name` from `SetBaseline`; that call now names
`AllTasks`, `From` and `Baseline`. `project-results.txt` is kept as the record
of that run, so rerun the lab to add the plans and their figures.

## Scenarios

### `ev-percent-0` — `ev-percent-0.mpp`

The same 10-day task at 100/h with no progress. BAC is 8 000, BCWS 4 000,
BCWP and ACWP 0. CPI cannot be formed (0/0), SPI is 0, EAC should be BAC and
TCPI 1 if Project adds the whole remaining budget when there is no performance
to project from.

Settles: the zero-division rules for CPI, SV %, CV %, SPI and TCPI, and
Project's EAC on an unstarted task (BAC, ACWP or 0).

Should become: `testPercent0`.

### `ev-percent-30` — `ev-percent-30.mpp`

A 10-day task at 100/h, so Baseline cost (BAC) is 8 000. The status date is the
end of day 5, half the baseline's working time, so BCWS is 4 000. At 30 %
complete BCWP is 2 400. Project's actual cost is 2 400 at this rate, so ACWP is
2 400, SV is -1 600, CV is 0, CPI is 1, SPI is 0.6 and EAC is 8 000.

Settles: BCWS spreads the baseline cost over the baseline's working time (half
the duration gives half the BAC), BCWP is BAC × % Complete, and a task with no
cost variance has EAC = BAC.

Should become: `testPercent30`.

### `ev-percent-50` — `ev-percent-50.mpp`

The same task at 50 %. BCWS and BCWP are both 4 000, SV and CV are 0, SPI and
CPI are 1, and EAC is 8 000.

Settles: the midpoint — BCWS at the status date and BCWP at the same progress
agree exactly, and the indices are 1 rather than 0.

Should become: `testPercent50`.

### `ev-percent-70` — `ev-percent-70.mpp`

The same task at 70 %. BCWS is still 4 000, BCWP is 5 600, SV and CV are
+1 600, SPI is 1.4, CPI is 1, and EAC is 8 000.

Settles: progress ahead of the plan does not change BCWS (it stays tied to the
status date) and positive variances keep EAC at BAC.

Should become: `testPercent70`.

### `ev-physical-40` — `ev-physical-40.mpp`

The same task with its earned value method on Physical % Complete, Physical %
Complete 40 and % Complete 30. BAC and BCWS are 8 000 and 4 000 as before; BCWP
should be 3 200, not 2 400, if Project earns value from Physical % Complete.

Settles: `ProjectTask.earnedValueMethod` / `physicalPercentComplete` and the
plan default: which percentage BCWP uses, and that the task's own method wins
over the plan's.

Should become: `testPhysical40`.

### `ev-summary` — `ev-summary.mpp`

A two-child summary: A (five days, 100/h) then B (five days, 100/h). The
status date is the end of A. A at 50 % and B at 20 %. The summary's BCWS should
be A's 4 000 plus B's 0, BCWP 2 000 + 800, and ACWP, BAC, EAC and VAC the sums
of the children's; the summary's SV, CV, SV %, CV %, CPI, SPI and TCPI come
from those totals.

Settles: whether Project rolls a summary's BCWS, BCWP, ACWP and BAC up by
addition, and how it shows the summary's SV, CV and indices. Both children run
at the same rate, so their CPIs are both 1 and the run does not distinguish a
summary EAC that adds the children's EACs from one that applies the EAC
formula to the summary totals.

Should become: `testSummary`.

### `ev-assignment` — `ev-assignment.mpp`

One 10-day task with one 100/h assignment, at 30 %. The task's BAC and BCWS are
8 000 and 4 000; the assignment's own earned value should use its assignment
baseline cost and actual cost, and the task's progress.

Settles: that the assignment figures are not just the task's figures, and
that an assignment with a single full-time resource carries the whole cost.

Should become: `testAssignment`.

### `ev-baseline-1` — `ev-baseline-1.mpp`

The same task at 100/h is baselined, then the rate is changed to 200/h and a
second baseline is saved. The plan's earned value baseline is set to Baseline1.
BAC should be 16 000, BCWS 8 000 and BCWP 4 800 (30 % of 16 000), not the
baseline-0 values.

Settles: `ProjectOptions.earnedValueBaseline` selects the slot, and the plan
setting's Project property name (`BaselineForEarnedValue`, with
`EarnedValueBaseline` tried as a fallback in the script).

Should become: `testBaseline1`.

## What the lab still has to settle

- The summary EAC roll-up: the code adds the children's EACs, as Project's
  field documentation describes. `ev-summary`'s children both have CPI 1, so
  the run cannot tell that apart from applying the EAC formula to the summary
  totals. A plan that gives one child a fixed cost (accruing at the start) or
  a cost per use would make the CPIs differ and settle it.
- EAC and TCPI when CPI is 0 (a task with no progress, or no actual cost): the
  code uses `ACWP + (BAC - BCWP)` for EAC and 0 for TCPI when its divisor is 0.
  `ev-percent-0` would confirm Project's EAC on an unstarted task.
- ACWP is the plan's stored actual cost; MPPKit has no timephased actual cost,
  so it cannot cut actuals off at the status date the way Project's timephased
  data can. A plan with actual work entered past the status date would show
  whether Project's ACWP excludes it.
- BCWS is spread evenly over the baseline's working time. A baselined task with
  a work contour or mixed resource rates would show how far Project's
  work-timed baseline cost departs from that simplification.
