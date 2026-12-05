# Lab recipes for issue #685 (roadmap #1146): Microsoft Project (Project for
# Microsoft 365 in the Windows lab, driven through its COM automation) as the
# oracle for resource calendars in every calculation. Runs after lib.ps1, which
# starts Project as $app; set $Only first to pick scenarios:
#   "`$Only = 'fixed-units-leave'" | cat lib.ps1 - lab.ps1 > job.ps1
# Each scenario builds a small plan (automatic tasks, 480 minutes to the day,
# project start Monday 4 Jan 2027, Standard calendar), lets Project calculate,
# saves it to C:\lab\out\resource-calendars\<name>.mpp and prints every task's
# start and finish, and each resource's work per day.
#
# Terminal output:
#   t: ID | Name | Start | Finish | Duration | Type | EffortDriven | IgnoreResourceCalendars
#   a: TaskID | Resource | Start | Finish | Units | Work
#   r: Name | MaxUnits | Overallocated | PeakUnits | Work
#   W: ResourceID | Day | Work
# Dates are yyyy-MM-ddTHH:mm; durations, work and timephased work are minutes.
# Each scenario runs in its own try/catch, so one failure never stops the rest.
if ($null -eq $Only) { $Only = '*' }
$BF = [Reflection.BindingFlags]
function Named($o, $method, [Collections.Specialized.OrderedDictionary]$a) {
  [System.__ComObject].InvokeMember($method, $BF::InvokeMethod, $null, $o, @($a.Values), $null, $null, [string[]]@($a.Keys))
}
function Err($e) { $m = $e.Exception; while ($m.InnerException) { $m = $m.InnerException }; "$($m.GetType().Name): $($m.Message)" }
# A property that may not be there (Overallocated, PeakUnits, Calendar, ...).
function G($o, $name) { try { [System.__ComObject].InvokeMember($name, $BF::GetProperty, $null, $o, $null) } catch { $null } }
# Set a property that may not be there; true when it took.
function Put($o, $name, $value) {
  try { [System.__ComObject].InvokeMember($name, $BF::SetProperty, $null, $o, @($value)) | Out-Null; return $true }
  catch { return $false }
}
function D($d) { if ($d -is [datetime]) { return $d.ToString('yyyy-MM-ddTHH:mm') }; if ($null -eq $d) { return '' }; return "$d" }
# Minutes from midnight on the lab's reference Monday.
function T([int]$minutes) { ([datetime]'2027-01-04').AddMinutes($minutes) }
$root = 'C:\lab\out\resource-calendars'

# The plan each scenario starts from: an empty automatic project on Monday 4 Jan 2027.
function NewPlan {
  $app.FileNew() | Out-Null
  $script:p = $app.Projects.Item($app.Projects.Count)
  $script:p.ProjectStart = [datetime]'2027-01-04'
  # Calculation is an Application option, not a project property; CalculateProject runs after each step.
}
# Add an automatic task; days * 480 minutes, unless days is null (a summary).
function Add($name, $days) {
  $t = $script:p.Tasks.Add($name)
  $t.Manual = $false
  if ($null -ne $days) { $t.Duration = [int]($days * 480) }
  $t
}
# Add a work resource with Max Units (1.0 = 100%).
function Res($name, $max) {
  $r = $script:p.Resources.Add($name)
  if ($null -ne $max) { $r.MaxUnits = $max }
  $r
}
function Calc { $app.CalculateProject() | Out-Null }
function SaveAs($file) {
  New-Item -ItemType Directory -Force $root | Out-Null
  Named $app 'FileSaveAs' ([ordered]@{ Name = "$root\$file" }) | Out-Null
}

# One day off on a resource's own calendar. Project's exception automation is
# not certain, so a refusal falls back to every Wednesday off and says so.
function DayOff($r, [datetime]$day) {
  $cal = $r.Calendar
  $finish = $day.AddDays(1).AddMinutes(-1)
  try {
    $e = $cal.Exceptions.Add($day, $finish, 1, 1)
    try { $e.Working = $false } catch {}
    "  note: $($r.Name) is off " + $day.ToString('yyyy-MM-dd') + " (Working=" + (G $e 'Working') + ")"
  } catch {
    $cal.Weekdays.Item(4).Working = $false
    "  note: one day off could not be added (" + (Err $_) + "); every Wednesday is off"
  }
}

# Make a weekday one working range. A resource calendar that inherits its week
# from its base has no working times of its own; it gets one added instead of
# editing a first time that is not there. A refused delete of the base
# calendar's second range leaves the fallback note in the transcript.
function SetDay($cal, [int]$weekday, [int]$from, [int]$to) {
  $wd = $cal.Weekdays.Item($weekday)
  if ($null -eq $wd) { throw "weekday $weekday is missing" }
  $wd.Working = $true
  $times = $wd.WorkingTimes
  if ($null -eq $times -or $times.Count -lt 1) {
    $wd.WorkingTimes.Add((T $from), (T $to)) | Out-Null
    return
  }
  try {
    for ($i = $times.Count; $i -gt 1; $i--) { $times.Item($i).Delete() }
  } catch {
    "  note: weekday $weekday kept extra working times (" + (Err $_) + ")"
  }
  $wt = $times.Item(1)
  $wt.Start = T $from
  $wt.End = T $to
}

# A resource calendar with 08:00-12:00 (or the hours given) Monday to Friday.
# A day the automation refuses is named and the other days still run, so the
# scenario saves a plan instead of failing.
function PartWeek($r, [int]$to = 720) {
  $cal = $r.Calendar
  foreach ($d in 2..6) {
    try { SetDay $cal $d 480 $to }
    catch { "  note: weekday $d could not be set (" + (Err $_) + ")" }
  }
  "  note: $($r.Name) works 08:00-" + (T $to).ToString('HH:mm') + " Monday to Friday"
}

# A Monday-Friday task calendar with one range a day, made from 24 Hours so the
# day starts with a single working time. A refusal falls back to 24 Hours.
function TaskCalendar($name, [int]$from, [int]$to) {
  try {
    $cal = $script:p.Calendars.Add($name, '24 Hours')
    if ($null -eq $cal) { $cal = $script:p.Calendars.Item($name) }
    if ($null -eq $cal) { throw "the $name calendar was not created" }
    $cal.Weekdays.Item(1).Working = $false
    $cal.Weekdays.Item(7).Working = $false
    foreach ($d in 2..6) { SetDay $cal $d $from $to }
    # The note goes to the transcript with Write-Host, not the pipeline: the
    # caller's $name must be the calendar name, not the note and the name as
    # an array.
    Write-Host ("  note: task calendar $name = Monday-Friday " + (T $from).ToString('HH:mm') + "-" + (T $to).ToString('HH:mm'))
    return $name
  } catch {
    Write-Host ("  note: a task calendar could not be made (" + (Err $_) + "); using 24 Hours")
    return '24 Hours'
  }
}

# "Scheduling ignores resource calendars". Project versions have named the
# property both ways; a version that exposes only the field is set through it.
function IgnoreResourceCalendars($t, [bool]$on) {
  $err = $null
  foreach ($n in @('IgnoreResourceCalendars', 'IgnoreResourceCalendar')) {
    try {
      [System.__ComObject].InvokeMember($n, $BF::SetProperty, $null, $t, @($on)) | Out-Null
      return
    } catch { $err = $_ }
  }
  try {
    $t.SetField($app.FieldNameToFieldConstant('Ignore Resource Calendars', 0), $on)
    return
  } catch { $err = $_ }
  "  note: IgnoreResourceCalendars could not be set (" + (Err $err) + ")"
}
# The flag for the transcript: the property, or the task field where that is
# how Project exposes it in this version.
function TaskIgnore($t) {
  $v = G $t 'IgnoreResourceCalendars'
  if ($null -ne $v) { return $v }
  try { return $t.GetField($app.FieldNameToFieldConstant('Ignore Resource Calendars', 0)) } catch { return '' }
}
function SetType($t, [int]$type) { Put $t 'Type' $type | Out-Null }
function SetEffortDriven($t, [bool]$on) { Put $t 'EffortDriven' $on | Out-Null }

# Task start/finish and the fields that decide how its resource calendar is used.
function Line($t) {
  @((G $t 'ID'), (G $t 'Name'), (D (G $t 'Start')), (D (G $t 'Finish')),
    (G $t 'Duration'), (G $t 'Type'), (G $t 'EffortDriven'),
    (TaskIgnore $t)) -join ' | '
}
function ALine($t, $a) {
  @((G $t 'ID'), (G $a 'ResourceName'), (D (G $a 'Start')), (D (G $a 'Finish')),
    (G $a 'Units'), (G $a 'Work')) -join ' | '
}
function RLine($r) {
  @((G $r 'Name'), (G $r 'MaxUnits'), (G $r 'Overallocated'),
    (G $r 'PeakUnits'), (G $r 'Work')) -join ' | '
}
# The resource's daily timephased work for the plan's first four weeks, in
# minutes. Type 25 is pjResourceTimescaledWork, unit 5 pjTimescaleDays.
function Daily($r) {
  $start = $script:p.ProjectStart
  $end = $start.AddDays(27)
  try { $values = $r.TimeScaleData($start, $end, 25, 5, 1) }
  catch { "  W | $($r.ID) | ? | TimeScaleData FAILED " + (Err $_); return }
  for ($i = 1; $i -le $values.Count; $i++) {
    $v = $values.Item($i)
    try { "  W | $($r.ID) | " + (D $v.Start) + " | " + $v.Value }
    catch { "  W | $($r.ID) | ? | ? (" + (Err $_) + ")" }
  }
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
    $r = $script:p.Resources.Item($i)
    "  r " + (RLine $r)
    Daily $r
  }
}
function LevelNow { $app.LevelNow($true) | Out-Null; Calc }

# One scenario: build, calculate, dump, save, act, dump again. A failure prints
# FAILED and the reason, then the plan is closed without saving, so the rest run.
function Scenario($name, [scriptblock]$body) {
  if (@($Only) -notcontains '*' -and @($Only) -notcontains $name) { return }
  try { "== $name =="; & $body }
  catch { "  $name : FAILED " + (Err $_) }
  try { while ($app.Projects.Count -gt 0) { $app.FileCloseEx(0) | Out-Null } } catch {}
}

"  (t: ID | Name | Start | Finish | Duration | Type | EffortDriven | IgnoreResourceCalendars)"
"  (a: TaskID | Resource | Start | Finish | Units | Work)"
"  (r: Name | MaxUnits | Overallocated | PeakUnits | Work)"
"  (W: ResourceID | Day | Work)"

# 1 fixed-units-leave: default (fixed units) task, resource off Wednesday.
Scenario 'fixed-units-leave' {
  NewPlan
  $r = Res 'Ana' 1.0
  DayOff $r ([datetime]'2027-01-06')
  $t = Add 'T' 3
  SetType $t 0
  $t.ResourceNames = 'Ana'
  Calc; Dump 'fixed units, leave'; SaveAs 'fixed-units-leave.mpp'
}

# 2 effort-driven-leave: the same task, effort driven. The work and duration
# stay; the finish moves to the day the resource is back.
Scenario 'effort-driven-leave' {
  NewPlan
  $r = Res 'Ana' 1.0
  DayOff $r ([datetime]'2027-01-06')
  $t = Add 'T' 3
  SetType $t 0
  SetEffortDriven $t $true
  $t.ResourceNames = 'Ana'
  Calc; Dump 'effort driven, leave'; SaveAs 'effort-driven-leave.mpp'
}

# 3 task-calendar: a one-day task on a 10:00-12:00 task calendar and a 100%
# resource. Project works the intersection: four two-hour days.
Scenario 'task-calendar' {
  NewPlan
  $r = Res 'Ana' 1.0
  $name = TaskCalendar 'Short' 600 720
  $t = Add 'T' 1
  $t.Calendar = $name
  $t.ResourceNames = 'Ana'
  Calc; Dump 'task calendar'; SaveAs 'task-calendar.mpp'
}

# 4 part-time-week: Ana works 08:00-12:00 Monday to Friday. A three-day task
# takes six four-hour days and the daily series shows four hours.
Scenario 'part-time-week' {
  NewPlan
  $r = Res 'Ana' 1.0
  PartWeek $r 720
  $t = Add 'T' 3
  $t.ResourceNames = 'Ana'
  Calc; Dump 'four-hour week'; SaveAs 'part-time-week.mpp'
}

# 5 ignore-resource-calendars: the same four-hour resource, first honoured and
# then ignored. Ignored, the task follows the Standard calendar and finishes
# on Wednesday; honoured, it finishes the following Monday.
Scenario 'ignore-resource-calendars' {
  NewPlan
  $r = Res 'Ana' 1.0
  PartWeek $r 720
  $t = Add 'T' 3
  $t.ResourceNames = 'Ana'
  Calc; Dump 'resource calendar honoured'; SaveAs 'ignore-resource-calendars-a.mpp'
  IgnoreResourceCalendars $t $true
  Calc; Dump 'resource calendar ignored'; SaveAs 'ignore-resource-calendars-b.mpp'
}

# 6 multi-resource: Ana is off Wednesday, Ben is not. A three-day task on both
# works each person's own days and finishes when Ana is done; a second task on
# Ana shows that the resource load keeps Ana's Wednesday empty.
Scenario 'multi-resource' {
  NewPlan
  $ana = Res 'Ana' 1.0; $ben = Res 'Ben' 1.0
  DayOff $ana ([datetime]'2027-01-06')
  $a = Add 'A' 3; $a.ResourceNames = 'Ana,Ben'
  $b = Add 'B' 1; $b.ResourceNames = 'Ana'
  Calc; Dump 'two resources, one with leave'; SaveAs 'multi-resource.mpp'
}

# 7 levelling-half-day: two half-day tasks on Ana. Their work together fills one
# eight-hour day, so Day by Day levelling leaves both on Monday morning.
Scenario 'levelling-half-day' {
  NewPlan
  $r = Res 'Ana' 1.0
  $a = Add 'A' 0.5; $b = Add 'B' 0.5
  $a.ResourceNames = 'Ana'; $b.ResourceNames = 'Ana'
  Calc; Dump 'before levelling'; SaveAs 'levelling-half-day-a.mpp'
  LevelNow; Dump 'after levelling'; SaveAs 'levelling-half-day-b.mpp'
}

# 8 levelling-leave: two three-day tasks on Ana, who is off Wednesday. Levelling
# moves one of them to a day Ana works; neither gets work on the Wednesday.
Scenario 'levelling-leave' {
  NewPlan
  $r = Res 'Ana' 1.0
  DayOff $r ([datetime]'2027-01-06')
  $a = Add 'A' 3; $b = Add 'B' 3
  $a.ResourceNames = 'Ana'; $b.ResourceNames = 'Ana'
  Calc; Dump 'before levelling'; SaveAs 'levelling-leave-a.mpp'
  LevelNow; Dump 'after levelling'; SaveAs 'levelling-leave-b.mpp'
}

# 9 fixed-duration-leave: an exploratory check. A fixed-duration task keeps its
# duration; the transcript shows whether Project moves its finish for leave.
Scenario 'fixed-duration-leave' {
  NewPlan
  $r = Res 'Ana' 1.0
  DayOff $r ([datetime]'2027-01-06')
  $t = Add 'T' 3
  SetType $t 1
  $t.ResourceNames = 'Ana'
  Calc; Dump 'fixed duration, leave'; SaveAs 'fixed-duration-leave.mpp'
}

# Close any plan still open and leave Project running (no Quit), as the other
# lab scripts do; the transcript ends here.
try { while ($app.Projects.Count -gt 0) { $app.FileCloseEx(0) | Out-Null } } catch {}
Stop-Transcript | Out-Null
