# Lab recipes for #685 (roadmap #1146): Microsoft Project (Project for Microsoft
# 365 in the Windows lab, driven through its COM automation) as the oracle for
# constraints as Project schedules them. Runs after lib.ps1, which starts
# Project as $app; set $Only first to pick scenarios:
#   "`$Only = 'snlt-link'" | cat lib.ps1 - lab.ps1 > job.ps1
# Each scenario builds a small plan (automatic tasks, 480 minutes to the day,
# project start Monday 4 Jan 2027, Standard calendar), lets Project calculate,
# saves it with "Tasks will always honor their constraint dates" on, then turns
# that option off, calculates and saves again. Before and after it prints one
# line per task:
#   t: ID | Name | Start | Finish | TotalSlack | ConstraintType | ConstraintDate
#      [| Summary]
# Dates are yyyy-MM-ddTHH:mm; slack is minutes. The plans land in
# C:\lab\out\constraints\<name>-on.mpp and <name>-off.mpp.
# Each scenario runs in its own try/catch, so one failure never stops the others.
# Set $Only before this script (see above) to pick scenarios; '*' runs all.
if ($null -eq $Only) { $Only = '*' }
$BF = [Reflection.BindingFlags]
function Named($o, $method, [Collections.Specialized.OrderedDictionary]$a) {
  [System.__ComObject].InvokeMember($method, $BF::InvokeMethod, $null, $o, @($a.Values), $null, $null, [string[]]@($a.Keys))
}
function Err($e) { $m = $e.Exception; while ($m.InnerException) { $m = $m.InnerException }; "$($m.GetType().Name): $($m.Message)" }
# A property that may not be there (ConstraintDate, Summary, ...).
function G($o, $name) { try { [System.__ComObject].InvokeMember($name, $BF::GetProperty, $null, $o, $null) } catch { $null } }
function D($d) { if ($d -is [datetime]) { return $d.ToString('yyyy-MM-ddTHH:mm') }; if ($null -eq $d) { return '' }; return "$d" }
$root = 'C:\lab\out\constraints'

# The plan each scenario starts from: an empty automatic project on Monday 4 Jan
# 2027, with the plan honouring its constraints (Project's default).
function NewPlan {
  $app.FileNew() | Out-Null
  $script:p = $app.Projects.Item($app.Projects.Count)
  $script:p.ProjectStart = [datetime]'2027-01-04'
  SetHonor $true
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
# Project's "Tasks will always honor their constraint dates" is a property of
# the Project, not the Application: Project has HonorConstraints, while the
# Application does not. Try both spellings on the plan first, then the
# Application names older versions used, and print when none takes it.
function SetHonor($value) {
  foreach ($n in @('HonorConstraints', 'TasksWillAlwaysHonorConstraintDates')) {
    try {
      [System.__ComObject].InvokeMember($n, $BF::SetProperty, $null, $script:p, @($value)) | Out-Null
      return
    } catch { $script:honorErr = $_ }
  }
  foreach ($n in @('HonorConstraints', 'TasksWillAlwaysHonorConstraintDates')) {
    try {
      [System.__ComObject].InvokeMember($n, $BF::SetProperty, $null, $app, @($value)) | Out-Null
      return
    } catch { $script:honorErr = $_ }
  }
  "  note: honor constraint dates could not be set: " + (Err $script:honorErr)
}
# Task constraint as Project numbers it: 0 ASAP, 1 ALAP, 2 Must Start On,
# 3 Must Finish On, 4 Start No Earlier Than, 5 Start No Later Than,
# 6 Finish No Earlier Than, 7 Finish No Later Than.
function Constraint($t, $kind, $date) {
  $t.ConstraintType = $kind
  $t.ConstraintDate = $date
}
function Line($t) {
  $s = @((G $t 'ID'), (G $t 'Name'), (D (G $t 'Start')), (D (G $t 'Finish')),
         (G $t 'TotalSlack'), (G $t 'ConstraintType'), (D (G $t 'ConstraintDate'))) -join ' | '
  if (G $t 'Summary') { $s += ' | Summary' }
  $s
}
function Dump($label) {
  if ($label) { "  -- $label --" }
  for ($i = 1; $i -le $script:p.Tasks.Count; $i++) {
    "  t " + (Line $script:p.Tasks.Item($i))
  }
}
# One scenario: build, calculate, save with honour on, turn it off, calculate,
# save again, print both. A failure prints FAILED and the reason, then the plan
# is closed without saving, so the rest run.
function Scenario($name, [scriptblock]$body) {
  if (@($Only) -notcontains '*' -and @($Only) -notcontains $name) { return }
  try { "== $name =="; & $body }
  catch { "  $name : FAILED " + (Err $_) }
  try { while ($app.Projects.Count -gt 0) { $app.FileCloseEx(0) | Out-Null } } catch {}
}

"  (t: ID | Name | Start | Finish | TotalSlack | ConstraintType | ConstraintDate | Summary)"

# 1 snlt-link: A (5d) then B (2d) with a Start No Later Than Wednesday 6 Jan.
# Honour on holds B at Wednesday (the overlap is negative slack on both);
# honour off lets A's finish push B to Monday 11 Jan.
Scenario 'snlt-link' {
  NewPlan
  $a = Add 'A' 5; $b = Add 'B' 2
  $b.Predecessors = "$($a.ID)"
  Constraint $b 5 ([datetime]'2027-01-06 08:00')
  Calc; SaveAs 'snlt-link-on.mpp'; Dump 'honour on'
  SetHonor $false; Calc; SaveAs 'snlt-link-off.mpp'; Dump 'honour off'
}

# 2 fnlt-link: the same tasks with a Finish No Later Than Thursday 7 Jan 17:00.
# Honour on holds B's finish on Thursday; honour off lets the link finish it on
# Tuesday 12 Jan.
Scenario 'fnlt-link' {
  NewPlan
  $a = Add 'A' 5; $b = Add 'B' 2
  $b.Predecessors = "$($a.ID)"
  Constraint $b 7 ([datetime]'2027-01-07 17:00')
  Calc; SaveAs 'fnlt-link-on.mpp'; Dump 'honour on'
  SetHonor $false; Calc; SaveAs 'fnlt-link-off.mpp'; Dump 'honour off'
}

# 3 mso-link: A (5d) then B (2d) with a Must Start On Wednesday 6 Jan 08:00.
# Honour on pins B's start to Wednesday; honour off follows the link to Monday
# 11 Jan. Both show whether the conflict appears as negative slack.
Scenario 'mso-link' {
  NewPlan
  $a = Add 'A' 5; $b = Add 'B' 2
  $b.Predecessors = "$($a.ID)"
  Constraint $b 2 ([datetime]'2027-01-06 08:00')
  Calc; SaveAs 'mso-link-on.mpp'; Dump 'honour on'
  SetHonor $false; Calc; SaveAs 'mso-link-off.mpp'; Dump 'honour off'
}

# 4 mfo-link: the same tasks with a Must Finish On Thursday 7 Jan 17:00.
Scenario 'mfo-link' {
  NewPlan
  $a = Add 'A' 5; $b = Add 'B' 2
  $b.Predecessors = "$($a.ID)"
  Constraint $b 3 ([datetime]'2027-01-07 17:00')
  Calc; SaveAs 'mfo-link-on.mpp'; Dump 'honour on'
  SetHonor $false; Calc; SaveAs 'mfo-link-off.mpp'; Dump 'honour off'
}

# 5 summary-snet: summary S over A (2d) then B (3d), with a Start No Earlier
# Than Monday 11 Jan 08:00 on S. The children move together to Monday.
Scenario 'summary-snet' {
  NewPlan
  $s = Add 'S' $null
  $a = Add 'A' 2; $b = Add 'B' 3
  $a.OutlineLevel = 2; $b.OutlineLevel = 2
  $b.Predecessors = "$($a.ID)"
  Constraint $s 4 ([datetime]'2027-01-11 08:00')
  Calc; SaveAs 'summary-snet-on.mpp'; Dump 'honour on'
  SetHonor $false; Calc; SaveAs 'summary-snet-off.mpp'; Dump 'honour off'
}

# 6 summary-fnlt: the same summary with a Finish No Later Than Wednesday 6 Jan
# 17:00. Project accepts it on a summary and caps the children's late dates
# (the overlap shows as negative slack) without moving their early dates.
# Honour off leaves the late dates and slack as the links give them. Project
# does not write the constraint back to the plan (the `-on` file has no
# ConstraintType and no ConstraintDate), but its late dates keep the effect.
Scenario 'summary-fnlt' {
  NewPlan
  $s = Add 'S' $null
  $a = Add 'A' 2; $b = Add 'B' 3
  $a.OutlineLevel = 2; $b.OutlineLevel = 2
  $b.Predecessors = "$($a.ID)"
  Constraint $s 7 ([datetime]'2027-01-06 17:00')
  Calc; SaveAs 'summary-fnlt-on.mpp'; Dump 'honour on'
  SetHonor $false; Calc; SaveAs 'summary-fnlt-off.mpp'; Dump 'honour off'
}

# Project allows only Start No Earlier Than and Finish No Later Than on a
# summary task. It rejects Start No Later Than and Finish No Earlier Than with
# "Invalid constraint", so there is no summary-snlt or summary-fnet scenario
# here; the earlier lab tried both and this is the fix.

# Close any plan still open and leave Project running (no Quit), as the example
# closes its plans; the transcript ends here.
try { while ($app.Projects.Count -gt 0) { $app.FileCloseEx(0) | Out-Null } } catch {}
Stop-Transcript | Out-Null
