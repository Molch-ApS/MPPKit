# Lab recipes for roadmap #1146: Microsoft Project (Project for Microsoft 365 in
# the Windows lab, driven through its COM automation) as the oracle for MPPKit's
# costs. Runs after lib.ps1, which starts Project as $app; set $Only first to
# pick scenarios, for example:
#   "`$Only = 'rate-change'" | cat lib.ps1 - lab.ps1 > job.ps1
# Each scenario builds a small plan (automatic tasks, 480 minutes to the day,
# project start Monday 4 Jan 2027, Standard calendar), lets Project calculate,
# saves it to C:\lab\out\costs\<name>.mpp and prints one line per task,
# assignment and resource:
#   T | ID | Name | Start | Finish | Duration | %Complete | FixedCost |
#       FixedCostAccrual | Cost | ActualCost | RemainingCost | [Summary]
#   A | TaskID | ResourceID | ResourceName | Units | Work | OvertimeWork |
#       CostRateTable | Cost | ActualCost | RemainingCost
#   R | ID | Name | Type | MaxUnits | StandardRate | OvertimeRate | CostPerUse |
#       AccrueAt | Cost | ActualCost | RemainingCost
#   RATE | ResourceID | Table | EffectiveDate | StandardRate | OvertimeRate |
#       CostPerUse
# Durations and work in minutes, dates as yyyy-MM-ddTHH:mm, money in the
# project currency. Each scenario runs in its own try/catch, so one failure
# never stops the others; a property whose name is not certain is tried inside
# that scenario and its failure printed as a note.
$Only = '*'
$BF = [Reflection.BindingFlags]
function Named($o, $method, [Collections.Specialized.OrderedDictionary]$a) {
  [System.__ComObject].InvokeMember($method, $BF::InvokeMethod, $null, $o, @($a.Values), $null, $null, [string[]]@($a.Keys))
}
function Err($e) { $m = $e.Exception; while ($m.InnerException) { $m = $m.InnerException }; "$($m.GetType().Name): $($m.Message)" }
# A property that may not be there (Cost, RemainingCost, OvertimeWork, ...).
function G($o, $name) { try { [System.__ComObject].InvokeMember($name, $BF::GetProperty, $null, $o, $null) } catch { $null } }
$root = 'C:\lab\out\costs'
function D($d) { if ($d -is [datetime]) { return $d.ToString('yyyy-MM-ddTHH:mm') }; if ($null -eq $d) { return '' }; return "$d" }

# The plan each scenario starts from: an empty automatic project on Monday 4 Jan 2027.
function NewPlan {
  $app.FileNew() | Out-Null
  $script:p = $app.Projects.Item($app.Projects.Count)
  $script:p.ProjectStart = [datetime]'2027-01-04'
}
# Add an automatic task; days * 480 minutes, unless days is null (a summary).
function Add($name, $days) {
  $t = $script:p.Tasks.Add($name)
  $t.Manual = $false
  if ($null -ne $days) { $t.Duration = $days * 480 }
  $t
}
function AddRes($name) { $script:p.Resources.Add($name) }
function Calc { $app.CalculateProject() | Out-Null }
function SaveAs($file) {
  New-Item -ItemType Directory -Force $root | Out-Null
  Named $app 'FileSaveAs' ([ordered]@{ Name = "$root\$file" }) | Out-Null
}
# A rate in one of a resource's cost rate tables. Project's PayRates collection
# is keyed by effective date; Add is the documented way to add one. It is
# called positionally: a named call says DISP_E_UNKNOWNNAME for its parameters,
# and some versions want the cost per use set on the returned rate.
function SetRate($r, $table, $effective, $std, $ot, $cpu) {
  $ct = $r.CostRateTables.Item($table)
  try {
    $ct.PayRates.Add([datetime]$effective, $std, $ot, $cpu) | Out-Null
    return
  } catch { "  note: PayRates.Add with a cost per use failed: " + (Err $_) }
  try {
    $pr = $ct.PayRates.Add([datetime]$effective, $std, $ot)
    $pr.CostPerUse = $cpu
    return
  } catch { "  note: PayRates.Add for table $table failed: " + (Err $_) }
  # Last resort: the collection's first rate, so the scenario still runs.
  try {
    $pr = $ct.PayRates.Item(1)
    $pr.StandardRate = $std; $pr.OvertimeRate = $ot; $pr.CostPerUse = $cpu
  } catch { "  note: could not set a pay rate: " + (Err $_) }
}
function TaskLine($t) {
  $s = @((G $t 'ID'), (G $t 'Name'), (D (G $t 'Start')), (D (G $t 'Finish')),
         (G $t 'Duration'), (G $t 'PercentComplete'), (G $t 'FixedCost'),
         (G $t 'FixedCostAccrual'), (G $t 'Cost'), (G $t 'ActualCost'),
         (G $t 'RemainingCost')) -join ' | '
  if (G $t 'Summary') { $s += ' | Summary' }
  '  T | ' + $s
}
function AssignmentLine($a) {
  '  A | ' + @((G $a 'TaskID'), (G $a 'ResourceID'), (G $a 'ResourceName'), (G $a 'Units'),
               (G $a 'Work'), (G $a 'OvertimeWork'), (G $a 'CostRateTable'),
               (G $a 'Cost'), (G $a 'ActualCost'), (G $a 'RemainingCost')) -join ' | '
}
function ResourceLine($r) {
  '  R | ' + @((G $r 'ID'), (G $r 'Name'), (G $r 'Type'), (G $r 'MaxUnits'),
               (G $r 'StandardRate'), (G $r 'OvertimeRate'), (G $r 'CostPerUse'),
               (G $r 'AccrueAt'), (G $r 'Cost'), (G $r 'ActualCost'),
               (G $r 'RemainingCost')) -join ' | '
}
function RateLines($r) {
  foreach ($n in 1..5) {
    try {
      foreach ($pr in $r.CostRateTables.Item($n).PayRates) {
        '  RATE | ' + @((G $r 'ID'), $n, (D (G $pr 'EffectiveDate')), (G $pr 'StandardRate'),
                        (G $pr 'OvertimeRate'), (G $pr 'CostPerUse')) -join ' | '
      }
    } catch {}
  }
}
function Dump($label) {
  if ($label) { "  -- $label --" }
  foreach ($i in 1..$script:p.Tasks.Count) { TaskLine $script:p.Tasks.Item($i) }
  # Index the assignment collection: enumerating it returns nothing.
  foreach ($i in 1..$script:p.Assignments.Count) { AssignmentLine $script:p.Assignments.Item($i) }
  foreach ($r in $script:p.Resources) { ResourceLine $r; RateLines $r }
}
# One scenario: build, calculate, save, print. A failure prints FAILED and the
# reason, then the plan is closed without saving, so the others still run.
function Scenario($name, [scriptblock]$body) {
  if ($Only -ne '*' -and $Only -notcontains $name) { return }
  try { "== $name =="; & $body }
  catch { "  $name : FAILED " + (Err $_) }
  try { while ($app.Projects.Count -gt 0) { $app.FileCloseEx(0) | Out-Null } } catch {}
}

"  (T | ID | Name | Start | Finish | Duration | %Complete | FixedCost | FixedCostAccrual | Cost | ActualCost | RemainingCost | Summary)"
"  (A | TaskID | ResourceID | ResourceName | Units | Work | OvertimeWork | CostRateTable | Cost | ActualCost | RemainingCost)"
"  (R | ID | Name | Type | MaxUnits | StandardRate | OvertimeRate | CostPerUse | AccrueAt | Cost | ActualCost | RemainingCost)"

# 1 standard-overtime: one 4d task with 8h of overtime at 120 against 80, at 0%
# and at 50% complete. Settles whether overtime is part of Work and how actual
# overtime cost follows the work done.
Scenario 'standard-overtime' {
  NewPlan
  $r = AddRes 'Ana'
  $r.StandardRate = 80; $r.OvertimeRate = 120; $r.AccrueAt = 3
  foreach ($pct in @(0, 50)) {
    $t = Add "T-$pct" 4
    $t.ResourceNames = 'Ana'
    Calc
    $a = $t.Assignments.Item(1)
    try { $a.OvertimeWork = 480 } catch { "  note: OvertimeWork not settable: " + (Err $_) }
    $t.PercentComplete = $pct
  }
  Calc; SaveAs 'standard-overtime.mpp'; Dump
}

# 2 rate-change: table A has 80 from 4 Jan and 100 from 6 Jan, so a 4d task has
# two days at each. Settles the exact day a dated rate takes force.
Scenario 'rate-change' {
  NewPlan
  $r = AddRes 'Ana'
  SetRate $r 1 '2027-01-04' 80 0 0
  SetRate $r 1 '2027-01-06' 100 0 0
  $t = Add 'T' 4
  $t.ResourceNames = 'Ana'
  Calc; SaveAs 'rate-change.mpp'; Dump
}

# 3 table-b: table A is 80 and table B is 150; the assignment uses B. Settles
# whether Assignment.CostRateTable is 0-based and what it returns.
Scenario 'table-b' {
  NewPlan
  $r = AddRes 'Ana'
  SetRate $r 1 '2027-01-04' 80 0 0
  SetRate $r 2 '2027-01-04' 150 0 0
  $t = Add 'T' 2
  $t.ResourceNames = 'Ana'
  Calc
  $a = $t.Assignments.Item(1)
  try { $a.CostRateTable = 1 } catch {
    "  note: CostRateTable = 1 failed: " + (Err $_)
    try { $a.CostRateTable = 'B' } catch { "  note: CostRateTable = B failed: " + (Err $_) }
  }
  Calc; SaveAs 'table-b.mpp'; Dump
}

# 4 cost-per-use: 125 an hour and 50 a use, 3d at 50%. Settles that cost per use
# is due once the assignment has started.
Scenario 'cost-per-use' {
  NewPlan
  $r = AddRes 'Ana'
  $r.StandardRate = 125; $r.CostPerUse = 50; $r.AccrueAt = 3
  $t = Add 'T' 3
  $t.ResourceNames = 'Ana'
  $t.PercentComplete = 50
  Calc; SaveAs 'cost-per-use.mpp'; Dump
}

# 5 work-accrual: three resources accrued at start (1), end (2) and prorated
# (3), each on tasks 0, 50 and 100% complete. Settles how actual cost accrues.
Scenario 'work-accrual' {
  NewPlan
  $names = @{ 1 = 'start'; 2 = 'end'; 3 = 'prorated' }
  foreach ($acc in @(1, 2, 3)) {
    $r = AddRes "R-$($names[$acc])"
    $r.StandardRate = 100; $r.AccrueAt = $acc
    foreach ($pct in @(0, 50, 100)) {
      $t = Add "T-$($names[$acc])-$pct" 2
      $t.ResourceNames = $r.Name
      $t.PercentComplete = $pct
    }
  }
  Calc; SaveAs 'work-accrual.mpp'; Dump
}

# 6 fixed-cost-accrual: a 400 fixed cost accrued at start (1), end (2) and
# prorated (3), at 0, 50 and 100% complete. Settles the fixed cost's actual part.
Scenario 'fixed-cost-accrual' {
  NewPlan
  $names = @{ 1 = 'start'; 2 = 'end'; 3 = 'prorated' }
  foreach ($acc in @(1, 2, 3)) {
    foreach ($pct in @(0, 50, 100)) {
      $t = Add "F-$($names[$acc])-$pct" 2
      $t.FixedCost = 400; $t.FixedCostAccrual = $acc
      $t.PercentComplete = $pct
    }
  }
  Calc; SaveAs 'fixed-cost-accrual.mpp'; Dump
}

# 7 material-fixed: a material resource at 25 a ton with 10 cost per use, and
# 4 tons on a 3d task. Settles that a fixed material amount is bought once.
Scenario 'material-fixed' {
  NewPlan
  $r = AddRes 'Steel'
  $r.Type = 1; $r.MaterialLabel = 'ton'
  $r.StandardRate = 25; $r.CostPerUse = 10; $r.AccrueAt = 3
  $t = Add 'T' 3
  $t.ResourceNames = 'Steel'
  Calc
  $a = $t.Assignments.Item(1)
  try { $a.Units = 4 } catch { "  note: Units = 4 failed: " + (Err $_) }
  Calc; SaveAs 'material-fixed.mpp'; Dump
}

# 8 material-variable: the same material bought at a rate. Project has no
# per-day standard rate; the "/d" lives in the assignment's units. Steel takes
# 2 units once and Sand 2 a day over 3d, so Project's work shows the quantity
# each assignment consumes.
Scenario 'material-variable' {
  NewPlan
  $r = AddRes 'Steel'
  $r.Type = 1; $r.MaterialLabel = 'ton'
  $r.StandardRate = 0; $r.CostPerUse = 5; $r.AccrueAt = 3
  $t = Add 'T-rate-per-day' 3
  $t.ResourceNames = 'Steel'
  Calc
  $a = $t.Assignments.Item(1)
  try { $a.Units = 2 } catch { "  note: Units = 2 failed: " + (Err $_) }

  $r2 = AddRes 'Sand'
  $r2.Type = 1; $r2.MaterialLabel = 'ton'
  $r2.StandardRate = 10; $r2.CostPerUse = 5; $r2.AccrueAt = 3
  $t2 = Add 'T-units-per-day' 3
  $t2.ResourceNames = 'Sand'
  Calc
  $a2 = $t2.Assignments.Item(1)
  try { $a2.Units = '2/d' } catch {
    "  note: Units = 2/d failed: " + (Err $_)
    try { $a2.Units = 2 } catch { "  note: Units = 2 failed: " + (Err $_) }
  }
  Calc; SaveAs 'material-variable.mpp'; Dump
}

# 9 cost-resource: a cost resource's 500 on a 2d task, with 200 actual. Settles
# that its assignment amount is the cost and rolls up unchanged.
Scenario 'cost-resource' {
  NewPlan
  $r = AddRes 'Travel'
  $r.Type = 2
  $t = Add 'T' 2
  $t.ResourceNames = 'Travel'
  Calc
  $a = $t.Assignments.Item(1)
  try { $a.Cost = 500 } catch { "  note: Assignment.Cost = 500 failed: " + (Err $_) }
  try { $a.ActualCost = 200 } catch { "  note: Assignment.ActualCost = 200 failed: " + (Err $_) }
  Calc; SaveAs 'cost-resource.mpp'; Dump
}

# Close any plan still open and leave Project running (no Quit), as the example
# closes its plans; the transcript ends here.
try { while ($app.Projects.Count -gt 0) { $app.FileCloseEx(0) | Out-Null } } catch {}
Stop-Transcript | Out-Null
