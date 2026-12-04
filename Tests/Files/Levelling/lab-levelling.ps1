# Lab recipes for issue #28 (roadmap #1146 phase 1): Microsoft Project (Project
# for Microsoft 365 in the Windows lab, driven through its COM automation) as the
# oracle for resource levelling, which MPPKit will build next. Runs after lib.ps1,
# which starts Project as $app; set $Only first to pick scenarios:
#   "`$Only = 'two-parallel'" | cat lib.ps1 - lab-levelling.ps1 > job.ps1
# Each scenario builds a small plan (automatic tasks, 480 minutes to the day,
# project start Monday 4 Jan 2027, Standard calendar, resources with the Max
# Units given), lets Project calculate, saves it to C:\lab\out\level\<name>-a.mpp
# before levelling, levels with LevelNow and the options given, then saves after
# (<name>-b.mpp, or the -split/-nosplit, -on/-off, -day/-hour and -c variants).
# Before and after it prints one line per task:
#   t: ID | Name | Start | Finish | Duration | LevelingDelay (min (format)) |
#      Priority | LevelingCanSplit | TotalSlack | FreeSlack | [Summary]
# one per assignment:
#   a: TaskID | Resource | Start | Finish | Work | Units | LevelingDelay
# and one per resource:
#   r: Name | Overallocated | PeakUnits
# Durations, work, delay and slack are minutes, dates are yyyy-MM-ddTHH:mm.
# Options are Project's documented Application properties, with the
# LevelingOptions method as a fallback; one that cannot be set is printed.
# Each scenario runs in its own try/catch, so one failure never stops the others.
# Set $Only before this script (see above) to pick scenarios; '*' runs all.
if ($null -eq $Only) { $Only = '*' }
$BF = [Reflection.BindingFlags]
function Named($o, $method, [Collections.Specialized.OrderedDictionary]$a) {
  [System.__ComObject].InvokeMember($method, $BF::InvokeMethod, $null, $o, @($a.Values), $null, $null, [string[]]@($a.Keys))
}
function Err($e) { $m = $e.Exception; while ($m.InnerException) { $m = $m.InnerException }; "$($m.GetType().Name): $($m.Message)" }
# A property that may not be there (Overallocated, PeakUnits, ...).
function G($o, $name) { try { [System.__ComObject].InvokeMember($name, $BF::GetProperty, $null, $o, $null) } catch { $null } }
function Field($o, $name, $kind = 0) { $o.GetField($app.FieldNameToFieldConstant($name, $kind)) }
function D($d) { if ($d -is [datetime]) { return $d.ToString('yyyy-MM-ddTHH:mm') }; if ($null -eq $d) { return '' }; return "$d" }
$root = 'C:\lab\out\level'

# The plan each scenario starts from: an empty automatic project on Monday 4 Jan 2027.
function NewPlan {
  $app.FileNew() | Out-Null
  $script:p = $app.Projects.Item($app.Projects.Count)
  $script:p.ProjectStart = [datetime]'2027-01-04'
  ResetOptions
}
# Add an automatic task; days * 480 minutes, unless days is null (a summary).
function Add($name, $days) {
  $t = $script:p.Tasks.Add($name)
  $t.Manual = $false
  if ($null -ne $days) { $t.Duration = $days * 480 }
  $t
}
# Add a resource with Max Units (1.0 = 100%).
function Res($name, $maxUnits) {
  $r = $script:p.Resources.Add($name)
  if ($null -ne $maxUnits) { $r.MaxUnits = $maxUnits }
  $r
}
function Calc { $app.CalculateProject() | Out-Null }
function SaveAs($file) {
  New-Item -ItemType Directory -Force $root | Out-Null
  Named $app 'FileSaveAs' ([ordered]@{ Name = "$root\$file" }) | Out-Null
}
# Task levelling delay in minutes, with the formatted field where Project has
# one: Project levels in elapsed days ("ed", MPPKit's levelingDelayUnits), a
# manual "2d" is working time.
function Delay($t) {
  $m = G $t 'LevelingDelay'
  $s = try { "$(Field $t 'Leveling Delay')" } catch { '' }
  if ($null -eq $m) { if ($s) { return "? min ($s)" }; return '' }
  if ($s) { return "$m min ($s)" }
  return "$m min"
}
# Assignments keep the delay in minutes; the field name is not theirs.
function ADelay($a) {
  $m = G $a 'LevelingDelay'
  if ($null -eq $m) { return '' }
  "$m min"
}
function Line($t) {
  $s = @((G $t 'ID'), (G $t 'Name'), (D (G $t 'Start')), (D (G $t 'Finish')),
         (G $t 'Duration'), (Delay $t), (G $t 'Priority'), (G $t 'LevelingCanSplit'),
         (G $t 'TotalSlack'), (G $t 'FreeSlack')) -join ' | '
  if (G $t 'Summary') { $s += ' | Summary' }
  $s
}
function ALine($t, $a) {
  @((G $t 'ID'), (G $a 'ResourceName'), (D (G $a 'Start')), (D (G $a 'Finish')),
    (G $a 'Work'), (G $a 'Units'), (ADelay $a)) -join ' | '
}
function RLine($r) {
  @((G $r 'Name'), (G $r 'Overallocated'), (G $r 'PeakUnits')) -join ' | '
}
function Dump($label) {
  if ($label) { "  -- $label --" }
  for ($i = 1; $i -le $script:p.Tasks.Count; $i++) {
    $t = $script:p.Tasks.Item($i)
    "  t " + (Line $t)
    for ($j = 1; $j -le $t.Assignments.Count; $j++) {
      "  a " + (ALine $t $t.Assignments.Item($j))
    }
  }
  for ($i = 1; $i -le $script:p.Resources.Count; $i++) {
    "  r " + (RLine $script:p.Resources.Item($i))
  }
}
# LevelingOptions takes the same choices under older names than the properties.
$script:OptArg = @{
  LevelingOrder = 'Order'
  LevelWithinSlack = 'DelayInSlack'; LevelingDelayInSlack = 'DelayInSlack'
  LevelingAutomatic = 'Automatic'
  LevelIndividualAssignments = 'LevelIndividualAssignments'
  LevelingCanSplit = 'LevelingCanSplit'; LevelingAdjustDates = 'LevelingAdjustDates'
  LevelProposedBookings = 'LevelProposedBookings'
  LevelManuallyScheduled = 'LevelManuallyScheduledTasks'
  LevelManuallyScheduledTasks = 'LevelManuallyScheduledTasks'
  LevelFreeformTasks = 'LevelFreeformTasks'
  LevelPeriodBasis = 'PeriodBasis'; LevelingPeriodBasis = 'PeriodBasis'
  LevelEntireProject = 'LevelEntireProject'; LevelFromDate = 'FromDate'; LevelToDate = 'ToDate'
}
# Set one levelling option straight on $app, then through LevelingOptions if the
# property is not there; print when neither takes it.
function SetOpt($names, $value) {
  $list = @($names)
  foreach ($n in $list) {
    try {
      [System.__ComObject].InvokeMember($n, $BF::SetProperty, $null, $app, @($value)) | Out-Null
      return
    } catch { $script:optErr = $_ }
  }
  foreach ($n in $list) {
    if ($script:OptArg.ContainsKey($n)) {
      $a = [ordered]@{}; $a[$script:OptArg[$n]] = $value
      try { Named $app 'LevelingOptions' $a | Out-Null; return } catch { $script:optErr = $_ }
    }
  }
  "  note: $($list[0]) could not be set: " + (Err $script:optErr)
}
# Project's default levelling options, so a scenario starts clean even after
# another one changed a setting. Order 1 = Standard, PeriodBasis 2 = Day by Day.
function ResetOptions {
  SetOpt 'LevelingOrder' 1
  SetOpt @('LevelWithinSlack','LevelingDelayInSlack') $false
  SetOpt 'LevelIndividualAssignments' $true
  SetOpt 'LevelingCanSplit' $true
  SetOpt 'LevelingAdjustDates' $false
  SetOpt 'LevelProposedBookings' $false
  SetOpt @('LevelManuallyScheduled','LevelManuallyScheduledTasks') $false
  SetOpt 'LevelFreeformTasks' $false
  SetOpt @('LevelPeriodBasis','LevelingPeriodBasis') 2
  SetOpt 'LevelEntireProject' $true
  SetOpt 'LevelingAutomatic' $false   # last, so a LevelingOptions fallback above cannot turn it on
}
# Level only a date range: the three properties together, or one LevelingOptions
# call if this Project has no such properties, so none of the three is missed.
function SetRange($from, $to) {
  try {
    [System.__ComObject].InvokeMember('LevelEntireProject', $BF::SetProperty, $null, $app, @($false)) | Out-Null
    [System.__ComObject].InvokeMember('LevelFromDate', $BF::SetProperty, $null, $app, @($from)) | Out-Null
    [System.__ComObject].InvokeMember('LevelToDate', $BF::SetProperty, $null, $app, @($to)) | Out-Null
    return
  } catch {}
  $a = [ordered]@{ LevelEntireProject = $false; FromDate = $from; ToDate = $to }
  try { Named $app 'LevelingOptions' $a | Out-Null }
  catch { "  note: level range could not be set: " + (Err $_) }
}
function LevelNow { $app.LevelNow($true) | Out-Null; Calc }
# Clear levelling (delays back to 0); Project's versions name the method either way.
function ClearLev {
  try { $app.LevelingClear($true) | Out-Null }
  catch { $app.ClearLeveling($true) | Out-Null }
  Calc
}
# One scenario: build, calculate, save, level, save, print. A failure prints
# FAILED and the reason, then the plan is closed without saving, so the rest run.
function Scenario($name, [scriptblock]$body) {
  if (@($Only) -notcontains '*' -and @($Only) -notcontains $name) { return }
  try { "== $name =="; & $body }
  catch { "  $name : FAILED " + (Err $_) }
  try { while ($app.Projects.Count -gt 0) { $app.FileCloseEx(0) | Out-Null } } catch {}
}

"  (t: ID | Name | Start | Finish | Duration | LevelingDelay (min (format)) | Priority | LevelingCanSplit | TotalSlack | FreeSlack | Summary)"
"  (a: TaskID | Resource | Start | Finish | Work | Units | LevelingDelay)"
"  (r: Name | Overallocated | PeakUnits)"

# 1 two-parallel: Ana on A (3d) and B (2d), no links; Project's default options.
Scenario 'two-parallel' {
  NewPlan
  Res 'Ana' 1.0 | Out-Null
  $a = Add 'A' 3; $b = Add 'B' 2
  $a.ResourceNames = 'Ana'; $b.ResourceNames = 'Ana'
  Calc; SaveAs 'two-parallel-a.mpp'; Dump 'before'
  LevelNow; SaveAs 'two-parallel-b.mpp'; Dump 'after'
}

# 2 order-id: five tasks of different lengths on Ana, no links; ID-only order.
Scenario 'order-id' {
  NewPlan
  Res 'Ana' 1.0 | Out-Null
  $a = Add 'A' 1; $b = Add 'B' 2; $c = Add 'C' 3; $d = Add 'D' 4; $e = Add 'E' 5
  foreach ($t in @($a, $b, $c, $d, $e)) { $t.ResourceNames = 'Ana' }
  Calc; SaveAs 'order-id-a.mpp'; Dump 'before'
  SetOpt 'LevelingOrder' 0                       # pjLevelID
  LevelNow; SaveAs 'order-id-b.mpp'; Dump 'after'
}

# 3 order-standard: the same five, B after A and D after C, so total slack
# differs; Standard order.
Scenario 'order-standard' {
  NewPlan
  Res 'Ana' 1.0 | Out-Null
  $a = Add 'A' 1; $b = Add 'B' 2; $c = Add 'C' 3; $d = Add 'D' 4; $e = Add 'E' 5
  foreach ($t in @($a, $b, $c, $d, $e)) { $t.ResourceNames = 'Ana' }
  $b.Predecessors = "$($a.ID)"; $d.Predecessors = "$($c.ID)"
  Calc; SaveAs 'order-standard-a.mpp'; Dump 'before'
  SetOpt 'LevelingOrder' 1                       # pjLevelStandard
  LevelNow; SaveAs 'order-standard-b.mpp'; Dump 'after'
}

# 4 order-priority: the same five and links, priorities 200/500/800/1000 on
# A/B/C/E (1000 is never levelled); Priority order.
Scenario 'order-priority' {
  NewPlan
  Res 'Ana' 1.0 | Out-Null
  $a = Add 'A' 1; $b = Add 'B' 2; $c = Add 'C' 3; $d = Add 'D' 4; $e = Add 'E' 5
  foreach ($t in @($a, $b, $c, $d, $e)) { $t.ResourceNames = 'Ana' }
  $b.Predecessors = "$($a.ID)"; $d.Predecessors = "$($c.ID)"
  $a.Priority = 200; $b.Priority = 500; $c.Priority = 800; $e.Priority = 1000
  Calc; SaveAs 'order-priority-a.mpp'; Dump 'before'
  SetOpt 'LevelingOrder' 2                       # pjLevelPriority
  LevelNow; SaveAs 'order-priority-b.mpp'; Dump 'after'
}

# 5 within-slack: A (4d) and B (2d) on Ana; B feeds C (1d, Ben), so B has one
# day of slack. Within-slack can move B one day, not the two it overlaps.
Scenario 'within-slack' {
  NewPlan
  Res 'Ana' 1.0 | Out-Null; Res 'Ben' 1.0 | Out-Null
  $a = Add 'A' 4; $b = Add 'B' 2; $c = Add 'C' 1
  $a.ResourceNames = 'Ana'; $b.ResourceNames = 'Ana'; $c.ResourceNames = 'Ben'
  $c.Predecessors = "$($b.ID)"
  Calc; SaveAs 'within-slack-a.mpp'; Dump 'before'
  SetOpt @('LevelWithinSlack','LevelingDelayInSlack') $true
  LevelNow; SaveAs 'within-slack-b.mpp'; Dump 'after'
}

# 6 can-split: A (5d) and B (2d) on Ana, B starts on day 3 by a Start No Earlier
# Than, so they clash Wed-Thu. Splitting on, then off.
Scenario 'can-split' {
  NewPlan
  Res 'Ana' 1.0 | Out-Null
  $a = Add 'A' 5; $b = Add 'B' 2
  $b.ConstraintType = 4; $b.ConstraintDate = [datetime]'2027-01-06 08:00'   # SNET
  $a.ResourceNames = 'Ana'; $b.ResourceNames = 'Ana'
  Calc; SaveAs 'can-split-a.mpp'; Dump 'before'
  SetOpt 'LevelingCanSplit' $true
  LevelNow; SaveAs 'can-split-split.mpp'; Dump 'after (can split)'
  ClearLev; Dump 'after clear'
  SetOpt 'LevelingCanSplit' $false
  LevelNow; SaveAs 'can-split-nosplit.mpp'; Dump 'after (no split)'
}

# 7 individual-assignments: X has Ana and Ben, Y has Ben, so Ben is
# over-allocated. Level assignments individually, then not.
Scenario 'individual-assignments' {
  NewPlan
  Res 'Ana' 1.0 | Out-Null; Res 'Ben' 1.0 | Out-Null
  $x = Add 'X' 3; $y = Add 'Y' 2
  $x.ResourceNames = 'Ana,Ben'; $y.ResourceNames = 'Ben'
  Calc; SaveAs 'individual-assignments-a.mpp'; Dump 'before'
  SetOpt 'LevelIndividualAssignments' $true
  LevelNow; SaveAs 'individual-assignments-on.mpp'; Dump 'after (individual on)'
  ClearLev; Dump 'after clear'
  SetOpt 'LevelIndividualAssignments' $false
  LevelNow; SaveAs 'individual-assignments-off.mpp'; Dump 'after (individual off)'
}

# 8 half-time: Ana at 50% Max Units; A (4d) then B (4d) at 50% each fit, then
# B at 100% is above her Max Units.
Scenario 'half-time' {
  NewPlan
  Res 'Ana' 0.5 | Out-Null
  $a = Add 'A' 4; $b = Add 'B' 4
  $b.Predecessors = "$($a.ID)"
  $a.ResourceNames = 'Ana'; $b.ResourceNames = 'Ana'
  Calc
  $a.Assignments.Item(1).Units = 0.5; $b.Assignments.Item(1).Units = 0.5
  Calc; SaveAs 'half-time-a.mpp'; Dump 'before (both at 50%)'
  $b.Assignments.Item(1).Units = 1.0
  Calc; SaveAs 'half-time-b.mpp'; Dump 'B at 100%, before levelling'
  LevelNow; SaveAs 'half-time-c.mpp'; Dump 'after levelling'
}

# 9 summary-and-milestone: over-allocated children A and B under summary S, and
# a top-level milestone M with Ana assigned.
Scenario 'summary-and-milestone' {
  NewPlan
  Res 'Ana' 1.0 | Out-Null
  $s = Add 'S' $null
  $a = Add 'A' 3; $b = Add 'B' 2; $m = Add 'M' 0
  $a.OutlineLevel = 2; $b.OutlineLevel = 2
  $a.ResourceNames = 'Ana'; $b.ResourceNames = 'Ana'; $m.ResourceNames = 'Ana'
  Calc; SaveAs 'summary-and-milestone-a.mpp'; Dump 'before'
  LevelNow; SaveAs 'summary-and-milestone-b.mpp'; Dump 'after'
}

# 10 clear: level, then ClearLeveling; every delay goes back to 0.
Scenario 'clear' {
  NewPlan
  Res 'Ana' 1.0 | Out-Null
  $a = Add 'A' 3; $b = Add 'B' 2
  $a.ResourceNames = 'Ana'; $b.ResourceNames = 'Ana'
  Calc; SaveAs 'clear-a.mpp'; Dump 'before'
  LevelNow; SaveAs 'clear-b.mpp'; Dump 'after levelling'
  ClearLev; SaveAs 'clear-c.mpp'; Dump 'after clear'
  $delays = @(for ($i = 1; $i -le $script:p.Tasks.Count; $i++) {
    $t = $script:p.Tasks.Item($i); "$((G $t 'Name'))=$((G $t 'LevelingDelay'))"
  })
  "  delays after ClearLeveling: " + ($delays -join ', ')
}

# 11 day-basis: two 4h tasks in the same Monday morning; level Day by Day, then
# Hour by Hour.
Scenario 'day-basis' {
  NewPlan
  Res 'Ana' 1.0 | Out-Null
  $a = Add 'A' 0.5; $b = Add 'B' 0.5   # 4h each, both Monday 08:00-12:00
  $a.ResourceNames = 'Ana'; $b.ResourceNames = 'Ana'
  Calc; SaveAs 'day-basis-a.mpp'; Dump 'before'
  SetOpt @('LevelPeriodBasis','LevelingPeriodBasis') 2    # pjDayByDay
  LevelNow; SaveAs 'day-basis-day.mpp'; Dump 'after (day by day)'
  ClearLev; Dump 'after clear'
  SetOpt @('LevelPeriodBasis','LevelingPeriodBasis') 1    # pjHourByHour
  LevelNow; SaveAs 'day-basis-hour.mpp'; Dump 'after (hour by hour)'
}

# 12 range: Ana's overlap is Mon-Tue (inside 4-5 Jan); Ben's is Thu-Fri
# (outside). Level only the range; print the out-of-range tasks before and after.
Scenario 'range' {
  NewPlan
  Res 'Ana' 1.0 | Out-Null; Res 'Ben' 1.0 | Out-Null
  $a = Add 'A' 3; $b = Add 'B' 2
  $c = Add 'C' 3; $d = Add 'D' 2
  $c.ConstraintType = 4; $c.ConstraintDate = [datetime]'2027-01-07 08:00'   # SNET Thu
  $d.ConstraintType = 4; $d.ConstraintDate = [datetime]'2027-01-07 08:00'
  $a.ResourceNames = 'Ana'; $b.ResourceNames = 'Ana'
  $c.ResourceNames = 'Ben'; $d.ResourceNames = 'Ben'
  Calc; SaveAs 'range-a.mpp'; Dump 'before'
  $outsideBefore = foreach ($t in @($c, $d)) {
    "$((G $t 'Name')) $(D (G $t 'Start'))-$(D (G $t 'Finish')) delay=$((G $t 'LevelingDelay'))"
  }
  SetRange ([datetime]'2027-01-04') ([datetime]'2027-01-05 17:00')
  LevelNow; SaveAs 'range-b.mpp'; Dump 'after (range 4-5 Jan)'
  $outsideAfter = foreach ($t in @($c, $d)) {
    "$((G $t 'Name')) $(D (G $t 'Start'))-$(D (G $t 'Finish')) delay=$((G $t 'LevelingDelay'))"
  }
  "  outside range before: " + ($outsideBefore -join '; ')
  "  outside range after:  " + ($outsideAfter -join '; ')
  SetOpt 'LevelEntireProject' $true   # put the next scenario back on all tasks
}

# Close any plan still open and leave Project running (no Quit), as the example
# closes its plans; the transcript ends here.
try { while ($app.Projects.Count -gt 0) { $app.FileCloseEx(0) | Out-Null } } catch {}
Stop-Transcript | Out-Null
