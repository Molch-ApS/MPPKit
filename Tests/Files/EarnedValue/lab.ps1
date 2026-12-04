# Lab recipes for issue #1146: Microsoft Project (Project for Microsoft 365 in
# the Windows lab, driven through its COM automation) as the oracle for MPPKit's
# earned value. Runs after lib.ps1, which starts Project as $app; set $Only first
# to pick scenarios, for example:
#   "`$Only = 'ev-summary'" | cat lib.ps1 - lab.ps1 > job.ps1
# Each scenario builds a 10-day task (or a two-child summary) with automatic
# tasks, 480 minutes to the day, project start Monday 4 Jan 2027, Standard
# calendar, saves it to C:\lab\out\ev\<name>.mpp and prints one line per task,
# its project summary and (where there is one) its assignment:
#   ID | Name | BCWS | BCWP | ACWP | SV | CV | CPI | SPI | EAC | VAC | TCPI |
#   BAC | [Summary]
# The status date is the end of day 5, Friday 8 Jan 2027 17:00. Amounts are in
# currency units and the indices are decimal, as Project shows them. Each
# scenario runs in its own try/catch, so one failure never stops the others.
if ($null -eq $Only) { $Only = '*' }
$BF = [Reflection.BindingFlags]
function Named($o, $method, [Collections.Specialized.OrderedDictionary]$a) {
  [System.__ComObject].InvokeMember($method, $BF::InvokeMethod, $null, $o, @($a.Values), $null, $null, [string[]]@($a.Keys))
}
function Err($e) { $m = $e.Exception; while ($m.InnerException) { $m = $m.InnerException }; "$($m.GetType().Name): $($m.Message)" }
# A property that may not be there (BAC, ProjectSummaryTask, ...).
function G($o, $name) { try { [System.__ComObject].InvokeMember($name, $BF::GetProperty, $null, $o, $null) } catch { $null } }
$root = 'C:\lab\out\ev'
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
function Calc { $app.CalculateProject() | Out-Null }
function SaveAs($file) {
  New-Item -ItemType Directory -Force $root | Out-Null
  Named $app 'FileSaveAs' ([ordered]@{ Name = "$root\$file" }) | Out-Null
}
# Project's Set Baseline, slot 0 = Baseline, 1...10 = Baseline1...10.
# Project.SetBaseline takes AllTasks, From and Baseline. The old call passed
# only the slot and fell back to naming BaselineType, an argument Project does
# not know ("Unknown name", DISP_E_UNKNOWNNAME), so every scenario failed before
# saving. Name the three arguments, and fail the scenario if neither object
# takes them rather than save a plan with the wrong baseline.
function SetBaseline($p, $slot) {
  $a = [ordered]@{ AllTasks = $true; From = 0; Baseline = $slot }
  try { Named $p 'SetBaseline' $a | Out-Null }
  catch { Named $script:app 'SetBaseline' $a | Out-Null }
}
# The plan setting that says which baseline earned value is measured against.
# It is a Project property; try the Application too for a build that moved it.
function SetEvBaseline($p, $slot) {
  $err = $null
  foreach ($o in @($p, $script:app)) {
    foreach ($n in @('BaselineForEarnedValue', 'EarnedValueBaseline')) {
      try { [System.__ComObject].InvokeMember($n, $BF::SetProperty, $null, $o, @($slot)); return }
      catch { $err = $_ }
    }
  }
  throw ("earned value baseline $slot could not be set: " + (Err $err))
}
# The eleven earned value figures, in the order the header shows them.
function Ev($o) {
  $vals = foreach ($n in @('BCWS', 'BCWP', 'ACWP', 'SV', 'CV', 'CPI', 'SPI', 'EAC', 'VAC', 'TCPI', 'BAC')) {
    $v = G $o $n
    if ($null -eq $v) { '' } else { "$v" }
  }
  $vals -join ' | '
}
function EvLine($t) {
  $s = @((G $t 'ID'), (G $t 'Name'), (Ev $t)) -join ' | '
  if (G $t 'Summary') { $s += ' | Summary' }
  $s
}
function EvAssignment($a) {
  @((G $a 'TaskID'), (G $a 'ResourceName'), (Ev $a)) -join ' | '
}
function DumpEv {
  foreach ($i in 1..$script:p.Tasks.Count) { "  " + (EvLine $script:p.Tasks.Item($i)) }
  $summary = G $script:p 'ProjectSummaryTask'
  if ($null -ne $summary) { "  project: " + (EvLine $summary) }
}
# One scenario: build, calculate, save, print. A failure prints FAILED and the
# reason, then the plan is closed without saving, so the others still run.
function Scenario($name, [scriptblock]$body) {
  if (@($Only) -notcontains '*' -and @($Only) -notcontains $name) { return }
  try { "== $name =="; & $body }
  catch { "  $name : FAILED " + (Err $_) }
  try { while ($app.Projects.Count -gt 0) { $app.FileCloseEx(0) | Out-Null } } catch {}
}

"  (ID | Name | BCWS | BCWP | ACWP | SV | CV | CPI | SPI | EAC | VAC | TCPI | BAC | Summary)"

# 1-4 ev-percent-0/30/50/70: a 10-day task at 100/h, baseline 8 000, status
# date at the end of day 5 (half the baseline planned, BCWS 4 000), at 0/30/50/70 %.
function EvPercent($pct, $file) {
  NewPlan
  $r = $script:p.Resources.Add('Ana')
  $r.StandardRate = '100/h'
  $t = Add 'T' 10
  $t.ResourceNames = 'Ana'
  Calc
  SetBaseline $script:p 0
  $script:p.StatusDate = [datetime]'2027-01-08 17:00'
  $t.PercentComplete = $pct
  Calc; SaveAs $file; DumpEv
}
Scenario 'ev-percent-0'  { EvPercent 0  'ev-percent-0.mpp' }
Scenario 'ev-percent-30' { EvPercent 30 'ev-percent-30.mpp' }
Scenario 'ev-percent-50' { EvPercent 50 'ev-percent-50.mpp' }
Scenario 'ev-percent-70' { EvPercent 70 'ev-percent-70.mpp' }

# 5 ev-physical-40: the same task on Physical % Complete at 40 %, with
# % Complete at 30 so BCWP shows which one Project earned.
Scenario 'ev-physical-40' {
  NewPlan
  $r = $script:p.Resources.Add('Ana')
  $r.StandardRate = '100/h'
  $t = Add 'T' 10
  $t.ResourceNames = 'Ana'
  Calc
  SetBaseline $script:p 0
  $script:p.StatusDate = [datetime]'2027-01-08 17:00'
  $t.PercentComplete = 30
  $t.EarnedValueMethod = 1
  $t.PhysicalPercentComplete = 40
  Calc; SaveAs 'ev-physical-40.mpp'; DumpEv
}

# 6 ev-summary: a two-child summary, A then B, each five days at 100/h; the
# status date lands at the end of A, so the summary's BCWS is A's 4 000 only.
Scenario 'ev-summary' {
  NewPlan
  $r = $script:p.Resources.Add('Ana')
  $r.StandardRate = '100/h'
  $s = Add 'Phase' $null
  $a = Add 'A' 5; $b = Add 'B' 5
  $a.OutlineLevel = 2; $b.OutlineLevel = 2
  $b.Predecessors = "$($a.ID)"
  $a.ResourceNames = 'Ana'; $b.ResourceNames = 'Ana'
  Calc
  SetBaseline $script:p 0
  $script:p.StatusDate = [datetime]'2027-01-08 17:00'
  $a.PercentComplete = 50
  $b.PercentComplete = 20
  Calc; SaveAs 'ev-summary.mpp'; DumpEv
}

# 7 ev-assignment: one 10-day task with one 100/h assignment; print the task,
# the project summary and the assignment's own earned value.
Scenario 'ev-assignment' {
  NewPlan
  $r = $script:p.Resources.Add('Ana')
  $r.StandardRate = '100/h'
  $t = Add 'T' 10
  $t.ResourceNames = 'Ana'
  Calc
  SetBaseline $script:p 0
  $script:p.StatusDate = [datetime]'2027-01-08 17:00'
  $t.PercentComplete = 30
  Calc; SaveAs 'ev-assignment.mpp'; DumpEv
  $a = $t.Assignments.Item(1)
  "  assignment: " + (EvAssignment $a)
}

# 8 ev-baseline-1: the same task, but a second baseline at 200/h and the plan's
# earned value baseline set to Baseline1. BCWS, BCWP and BAC should follow
# baseline 1 (8 000 / 4 800 / 16 000), not baseline 0.
Scenario 'ev-baseline-1' {
  NewPlan
  $r = $script:p.Resources.Add('Ana')
  $r.StandardRate = '100/h'
  $t = Add 'T' 10
  $t.ResourceNames = 'Ana'
  Calc
  SetBaseline $script:p 0
  $r.StandardRate = '200/h'
  Calc
  SetBaseline $script:p 1
  SetEvBaseline $script:p 1
  $script:p.StatusDate = [datetime]'2027-01-08 17:00'
  $t.PercentComplete = 30
  Calc; SaveAs 'ev-baseline-1.mpp'; DumpEv
}

# Close any plan still open and leave Project running (no Quit), as the example
# closes its plans; the transcript ends here.
try { while ($app.Projects.Count -gt 0) { $app.FileCloseEx(0) | Out-Null } } catch {}
Stop-Transcript | Out-Null
