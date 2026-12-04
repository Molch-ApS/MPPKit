# Lab recipes for issue #685: Microsoft Project (Project for Microsoft 365 in the
# Windows lab, driven through its COM automation) as the oracle for MPPKit's
# resource load. Runs after lib.ps1, which starts Project as $app; set $Only first
# to pick scenarios, for example:
#   "`$Only = 'overlap'" | cat lib.ps1 - lab.ps1 > job.ps1
# Each scenario builds a small plan (automatic tasks, 480 minutes to the day,
# project start Monday 4 Jan 2027, Standard calendar), lets Project calculate,
# saves it to C:\lab\out\load\<name>.mpp and prints, per resource:
#   ID | Name | MaxUnits | Overallocated | PeakUnits | Work
# per assignment:
#   TaskID | Resource | Start | Finish | Units | Work
# and the resource's daily timephased work for the plan's first two weeks
# (pjResourceTimescaledWork, pjTimescaleDays), in minutes:
#   W | ResourceID | Day | Work
# Durations, work and timephased work are in minutes, dates as
# yyyy-MM-ddTHH:mm. Each scenario runs in its own try/catch, so one failure
# never stops the others.
$Only = '*'
$BF = [Reflection.BindingFlags]
function Named($o, $method, [Collections.Specialized.OrderedDictionary]$a) {
  [System.__ComObject].InvokeMember($method, $BF::InvokeMethod, $null, $o, @($a.Values), $null, $null, [string[]]@($a.Keys))
}
function Err($e) { $m = $e.Exception; while ($m.InnerException) { $m = $m.InnerException }; "$($m.GetType().Name): $($m.Message)" }
# A property that may not be there (Overallocated, PeakUnits, Calendar, ...).
function G($o, $name) { try { [System.__ComObject].InvokeMember($name, $BF::GetProperty, $null, $o, $null) } catch { $null } }
$root = 'C:\lab\out\load'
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
  # Minutes must be an integer: Project refuses a fractional Duration (240.0)
  # with InvalidCastException, so half-day durations cast to Int.
  if ($null -ne $days) { $t.Duration = [int]($days * 480) }
  $t
}
# Add a work resource, 100% unless max is given.
function Res($name, $max) {
  $r = $script:p.Resources.Add($name)
  if ($null -ne $max) { $r.MaxUnits = $max }
  $r
}
# Pin a task's start with Start No Earlier Than (constraint type 4).
function StartOn($t, [datetime]$day) { $t.ConstraintType = 4; $t.ConstraintDate = $day }
function Calc { $app.CalculateProject() | Out-Null }
function SaveAs($file) {
  New-Item -ItemType Directory -Force $root | Out-Null
  Named $app 'FileSaveAs' ([ordered]@{ Name = "$root\$file" }) | Out-Null
}

# The first two weeks of a resource's daily timephased work, in minutes.
# Type 25 is pjResourceTimescaledWork, unit 5 pjTimescaleDays.
function Daily($r) {
  $start = $script:p.ProjectStart
  $end = $start.AddDays(13)
  try { $values = $r.TimeScaleData($start, $end, 25, 5, 1) }
  catch { "  " + $r.Name + " : TimeScaleData FAILED " + (Err $_); return }
  for ($i = 1; $i -le $values.Count; $i++) {
    $v = $values.Item($i)
    # Read the TimeScaleValue's properties directly: late-bound GetProperty on
    # this RCW returns null, which is why earlier runs printed empty W lines.
    try { "  W | $($r.ID) | " + (D $v.Start) + " | " + $v.Value }
    catch { "  W | $($r.ID) | ? | ? (" + (Err $_) + ")" }
  }
}

# Per resource Overallocated, PeakUnits and Work, per assignment its dates and
# work, then the daily work of the plan's first two weeks.
function Dump {
  for ($i = 1; $i -le $script:p.Resources.Count; $i++) {
    $r = $script:p.Resources.Item($i)
    "  R | $($r.ID) | $($r.Name) | MaxUnits=" + (G $r 'MaxUnits') +
      " | Overallocated=" + (G $r 'Overallocated') +
      " | PeakUnits=" + (G $r 'PeakUnits') + " | Work=" + (G $r 'Work')
  }
  for ($i = 1; $i -le $script:p.Tasks.Count; $i++) {
    $t = $script:p.Tasks.Item($i)
    for ($j = 1; $j -le $t.Assignments.Count; $j++) {
      $a = $t.Assignments.Item($j)
      "  A | $($t.ID) | " + (G $a 'ResourceName') + " | " + (D (G $a 'Start')) +
        " | " + (D (G $a 'Finish')) + " | Units=" + (G $a 'Units') + " | Work=" + (G $a 'Work')
    }
  }
  for ($i = 1; $i -le $script:p.Resources.Count; $i++) { Daily ($script:p.Resources.Item($i)) }
}

# Make a single day off on a resource's own calendar. Project's exception
# automation is not certain, so a refusal falls back to every Wednesday off,
# which is still a day off inside the task.
function DayOff($r, [datetime]$day) {
  $cal = $r.Calendar
  $finish = $day.AddDays(1).AddMinutes(-1)
  try {
    # Type 1 is a daily exception; with one occurrence the finish settles it.
    # The two-date form alone made Project ask for a finish date.
    $e = $cal.Exceptions.Add($day, $finish, 1, 1)
    try { $e.Working = $false } catch {}
    "  note: $($r.Name) is off " + $day.ToString('yyyy-MM-dd') + " (Working=" + (G $e 'Working') + ")"
  } catch {
    $cal.Weekdays.Item(4).Working = $false
    "  note: one day off could not be added (" + (Err $_) + "); every Wednesday is off"
  }
}

# A Monday-Friday 08:00-12:00 task calendar, made from 24 Hours so each day has
# one working range to adjust. A refusal falls back to Project's own 24 Hours.
function MorningCalendar {
  try {
    $cal = $script:p.Calendars.Add('Mornings', '24 Hours')
    # Add can return nothing through late binding even when it made the
    # calendar; fetch it by name in that case.
    if ($null -eq $cal) { $cal = $script:p.Calendars.Item('Mornings') }
    if ($null -eq $cal) { throw "the Mornings calendar was not created" }
    foreach ($d in 2..6) {
      $wd = $cal.Weekdays.Item($d)
      if ($null -eq $wd) { throw "weekday $d is missing" }
      $wd.Working = $true
      $times = $wd.WorkingTimes
      if ($null -eq $times -or $times.Count -lt 1) { throw "weekday $d has no working time" }
      $wt = $times.Item(1)
      $wt.Start = [datetime]'2027-01-04 08:00'
      $wt.End = [datetime]'2027-01-04 12:00'
    }
    Write-Host "  note: task calendar Mornings = Monday-Friday 08:00-12:00"
    return 'Mornings'
  } catch {
    Write-Host ("  note: a morning calendar could not be made (" + (Err $_) + "); using 24 Hours")
    return '24 Hours'
  }
}

# One scenario: build, calculate, save, print. A failure prints FAILED and the
# reason, then the plan is closed without saving, so the others still run.
function Scenario($name, [scriptblock]$body) {
  if ($Only -ne '*' -and $Only -notcontains $name) { return }
  try { "== $name =="; & $body }
  catch { "  $name : FAILED " + (Err $_) }
  try { while ($app.Projects.Count -gt 0) { $app.FileCloseEx(0) | Out-Null } } catch {}
}

"  (R | ID | Name | MaxUnits | Overallocated | PeakUnits | Work)"
"  (A | TaskID | Resource | Start | Finish | Units | Work)"
"  (W | ResourceID | Day | Work)"

# 1 overlap: two 100% tasks over the same three days are overallocated; each
# day has 16 hours of work against 8 available, and PeakUnits is 200%.
Scenario 'overlap' {
  NewPlan
  $r = Res 'Ana' $null
  $a = Add 'A' 3; $b = Add 'B' 3
  $a.ResourceNames = 'Ana'; $b.ResourceNames = 'Ana'
  Calc; SaveAs 'overlap.mpp'; Dump
}

# 2 part-max: a 50%-max resource booked at 50% does 4 hours of work in an
# 8-hour day. It is full, not overallocated, and PeakUnits is 50%.
Scenario 'part-max' {
  NewPlan
  $r = Res 'Ana' 0.5
  $t = Add 'T' 1
  $t.ResourceNames = 'Ana'
  try { $t.Assignments.Item(1).Units = 0.5 }
  catch { "  note: assignment units could not be set to 0.5: " + (Err $_) }
  Calc; SaveAs 'part-max.mpp'; Dump
}

# 3 day-off: a 3-day task on a resource with a day off inside it works 8 hours
# on Monday, Tuesday and Thursday and none on Wednesday.
Scenario 'day-off' {
  NewPlan
  $r = Res 'Ana' $null
  DayOff $r ([datetime]'2027-01-06')
  $t = Add 'T' 3
  $t.ResourceNames = 'Ana'
  Calc; SaveAs 'day-off.mpp'; Dump
}

# 4 task-calendar: a 2-day task on a 08:00-12:00 calendar is four mornings,
# 4 hours each, finishing Thursday noon. If Project refuses the calendar, the
# fallback 24 Hours task calendar still shows the resource's 8-hour day.
Scenario 'task-calendar' {
  NewPlan
  $r = Res 'Ana' $null
  $name = MorningCalendar
  $t = Add 'T' 2
  $t.Calendar = $name
  $t.ResourceNames = 'Ana'
  Calc; SaveAs 'task-calendar.mpp'; Dump
}

# 5 half-day: a 240-minute task is 4 hours of work on Monday morning. The
# resource is at 100% while it works, but the day is only half full.
Scenario 'half-day' {
  NewPlan
  $r = Res 'Ana' $null
  $t = Add 'T' 0.5
  $t.ResourceNames = 'Ana'
  Calc; SaveAs 'half-day.mpp'; Dump
}

# 6 weekend: a 2-day task starting Thursday works Thursday and Friday, then
# Monday; Saturday and Sunday are zeroes in the daily series.
Scenario 'weekend' {
  NewPlan
  $r = Res 'Ana' $null
  $t = Add 'T' 2
  StartOn $t ([datetime]'2027-01-07 08:00')
  $t.ResourceNames = 'Ana'
  Calc; SaveAs 'weekend.mpp'; Dump
}

# 7 peak-week: 50% Monday to Thursday and 60% Wednesday to Friday meet at
# 110% on Wednesday and Thursday: 8.8 hours against 8, so overallocated.
Scenario 'peak-week' {
  NewPlan
  $r = Res 'Ana' $null
  $a = Add 'A' 4
  $b = Add 'B' 3
  $b.ConstraintType = 4; $b.ConstraintDate = [datetime]'2027-01-06 08:00'
  $a.ResourceNames = 'Ana'; $b.ResourceNames = 'Ana'
  try { $a.Assignments.Item(1).Units = 0.5; $b.Assignments.Item(1).Units = 0.6 }
  catch { "  note: assignment units could not be set: " + (Err $_) }
  Calc; SaveAs 'peak-week.mpp'; Dump
}

# 8 half-day-pair: two half-day tasks in the same morning meet at 200%, but
# their 4 + 4 hours fill exactly the 8-hour day, so Project does not call the
# resource overallocated. This is the work-versus-units case in one plan.
Scenario 'half-day-pair' {
  NewPlan
  $r = Res 'Ana' $null
  $a = Add 'A' 0.5; $b = Add 'B' 0.5
  $a.ResourceNames = 'Ana'; $b.ResourceNames = 'Ana'
  Calc; SaveAs 'half-day-pair.mpp'; Dump
}

# Close any plan still open and leave Project running (no Quit), as the example
# closes its plans; the transcript ends here.
try { while ($app.Projects.Count -gt 0) { $app.FileCloseEx(0) | Out-Null } } catch {}
Stop-Transcript | Out-Null
