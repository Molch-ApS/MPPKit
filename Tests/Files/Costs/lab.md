# Costs lab (#1146)

`lab.ps1` builds each plan from scratch in Project for Microsoft 365 (automatic
tasks, 480 minutes to the day, project start Monday 4 January 2027, Standard
calendar), calculates it, saves it as `C:\lab\out\costs\<name>.mpp`, and prints
one line per task, assignment and resource with Cost, ActualCost,
RemainingCost and FixedCost, plus every pay rate in each resource's tables A to
E. The saved plans are under `Tests/Files/costs` and each test in
`CostCalculationTests` reads one, works its costs out again, and checks them
against what Project wrote in the file and printed here.

| Scenario | Plan | What it settles | Test it became |
|---|---|---|---|
| `standard-overtime` | Ana at 80/h and 120/h overtime; two 4d tasks, each with 8h overtime, at 0 and 50% complete | Overtime is part of Work, costs the overtime rate, and shortened the task to 3d; at 50% half the overtime is actual | `testStandardOvertimePlanMatchesProject` |
| `rate-change` | Ana's table A: 80 from 4 Jan, 100 from 6 Jan; one 4d task | The exact moment a dated rate takes force (start of 6 Jan) and that the task carries two days at each rate | `testRateChangePlanMatchesProject` (this run saved one rate; see below) |
| `table-b` | Table A 80, table B 150; a 2d assignment on table B | `Assignment.CostRateTable` is 0-based (A is 0, B is 1) and the assignment costs table B | `testTableBPlanMatchesProject` |
| `cost-per-use` | 125/h and 50 a use, 3d at 50% | Cost per use is charged once and falls into actual cost as soon as the assignment has started | `testCostPerUsePlanMatchesProject` |
| `work-accrual` | Three resources accrued start, end and prorated, each on 2d tasks at 0, 50 and 100% | Project's actual-cost split for work under each accrual | `testWorkAccrualPlanMatchesProject` |
| `fixed-cost-accrual` | A 400 fixed cost accrued start, end and prorated on 2d tasks at 0, 50 and 100% | A task's fixed-cost actual part follows its own accrual, independent of resources | `testFixedCostAccrualPlanMatchesProject` |
| `material-fixed` | A material resource at 25 a ton, 10 a use, and 4 tons on a 3d task | A fixed material amount costs the 4 tons once, plus cost per use | `testMaterialFixedPlanMatchesProject` |
| `material-variable` | A material at 10 a unit and 5 a use, 2 units once and 2/d over 3d | The `/d` lives in the assignment's units; the assignment's work is the quantity consumed (6 tons), so the cost is 65 | `testMaterialVariablePlanMatchesProject` |
| `cost-resource` | A cost resource with an assignment Cost of 500 and ActualCost of 200 on a 2d task | A cost resource is a work resource with no rates; its assignment amount is its own cost and rolls up unchanged | `testCostResourcePlanMatchesProject` |

## What the lab settled

- **Overtime Work** is assignment field 9, var data, in thousandths of a
  minute. It sits on top of the task's duration: adding 8h to a 4d task made
  the duration 3d and kept 32h of work. `MPP14Reader` now reads it.
- **Overtime is spread over the regular work** in each rate period, and the
  actual part is the same share of the work done. At 50% both the regular and
  overtime actuals are half.
- **Material quantity** is in the assignment's work: a fixed 4 tons is work 4,
  and 2 a day over 3d is units 0.25 (an hour) and work 6. The cost is the work
  quantity at the rate plus cost per use. `materialRatePerDay` is only needed
  for a plan built in code, where no work has been laid out.
- **A cost resource's kind is in Fixed2Meta byte 8 bit 0x10**, not the fixed
  rate-format field: Project saves it with that bit set, no rates, and keeps
  its assignment cost. (Before #1140 MPPKit read it as work.)

## Fixes to lab.ps1 after this run

- `SetRate` now calls `PayRates.Add` positionally. The named call failed with
  `DISP_E_UNKNOWNNAME`; the old fallback overwrote table A's first rate, which
  is why `rate-change` saved a single 100/h rate. The next run will add the
  dated rates, and its plans will differ from the ones committed here.
- `Dump` indexes `Assignments` instead of enumerating it; enumerating the COM
  collection printed no assignment lines, so this run's transcript has only
  task and resource lines.
- `material-variable` no longer tries `StandardRate = '10/d'` (Project rejects
  it: "This is not a valid rate value"). The `/d` is in the assignment's units.
