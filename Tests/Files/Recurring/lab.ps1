# Lab recipes for issue #28 (roadmap #1146): Microsoft Project (Project for
# Microsoft 365 in the Windows lab, driven through its COM automation) as the
# oracle for recurring tasks, which MPPKit reads and writes. Runs after lib.ps1,
# which starts Project as $app; set $Only first to pick scenarios:
#   "`$Only = 'weekly-mon-wed-fri'" | cat lib.ps1 - lab.ps1 > job.ps1
#
# Each scenario builds a small plan (automatic tasks, 480 minutes to the day,
# project start Monday 4 Jan 2027, Standard calendar), inserts one recurring
# task with Application.RecurringTaskInsert and the pattern it names, lets
# Project calculate, then saves it to C:\lab\out\recurring\<name>.mpp.
#
# Application.RecurringTaskInsert takes no COM arguments: it opens the modal
# Recurring Task Information dialog. An unattended run cannot close that
# dialog, so the script refuses to open it and fails the scenario with the
# pattern to enter, unless $Dialog is set. For a run with an operator, prepend
#   "`$Dialog = `$true"
# and complete the dialog the note prints for each scenario.
#
# Before saving it prints one line per task:
#   t: ID | Name | OutlineLevel | Start | Finish | Duration | Recurring |
#      Summary | ConstraintType | ConstraintDate | Priority
if ($null -eq $Only) { $Only = '*' }
if ($null -eq $Dialog) { $Dialog = $false }
$BF = [Reflection.BindingFlags]
function Named($o, $method, [Collections.Specialized.OrderedDictionary]$a) {
  [System.__ComObject].InvokeMember($method, $BF::InvokeMethod, $null, $o, @($a.Values), $null, $null, [string[]]@($a.Keys))
}
function Err($e) { $m = $e.Exception; while ($m.InnerException) { $m = $m.InnerException }; "$($m.GetType().Name): $($m.Message)" }
function G($o, $name) { try { [System.__ComObject].InvokeMember($name, $BF::GetProperty, $null, $o, $null) } catch { $null } }
function D($d) { if ($d -is [datetime]) { return $d.ToString('yyyy-MM-ddTHH:mm') }; if ($null -eq $d) { return '' }; return "$d" }
$root = 'C:\lab\out\recurring'

# The plan each scenario starts from: an empty automatic project on Monday 4 Jan 2027.
function NewPlan {
  $app.FileNew() | Out-Null
  $script:p = $app.Projects.Item($app.Projects.Count)
  $script:p.ProjectStart = [datetime]'2027-01-04'
  $script:p.DefaultStartTime = [datetime]'1900-01-01 08:00'
  $script:p.DefaultFinishTime = [datetime]'1900-01-01 17:00'
}
function SaveAs($file) {
  New-Item -ItemType Directory -Force $root | Out-Null
  Named $app 'FileSaveAs' ([ordered]@{ Name = "$root\$file" }) | Out-Null
}
# Project's RecurrenceType values are 1 daily, 4 weekly, 8 monthly, 16 yearly.
# MonthlyType is 1 day-of-month, 2 weekday-of-month.
function Insert($name, $duration, $start, $finish, $type, $occurrences,
                $monthlyType, $dayOfMonth, $monthOfYear, $dayOfWeek,
                $weekOfMonth, $weeklyDays, $interval, $workingDaysOnly) {
  $pattern = "name '$name', duration $duration min, start $(D $start), finish $(D $finish), " +
             "type $type, occurrences $occurrences, monthlyType $monthlyType, day $dayOfMonth, " +
             "month $monthOfYear, weekday $dayOfWeek, week $weekOfMonth, weeklyDays $weeklyDays, " +
             "interval $interval, workingDaysOnly $workingDaysOnly"
  if (-not $Dialog) {
    throw ("RecurringTaskInsert takes no COM arguments: it opens the modal Recurring Task " +
           "Information dialog, which an unattended run cannot close. Set `$Dialog = `$true " +
           "and complete: " + $pattern)
  }
  # Print before the modal call, so the operator can read the values.
  "  note: complete the Recurring Task Information dialog with:"
  "        $pattern"
  [System.__ComObject].InvokeMember('RecurringTaskInsert', $BF::InvokeMethod, $null, $app, @()) | Out-Null
  if ($script:p.Tasks.Count -eq 0) { throw ("RecurringTaskInsert made no task: " + $pattern) }
}
function Line($t) {
  @((G $t 'ID'), (G $t 'Name'), (G $t 'OutlineLevel'), (D (G $t 'Start')), (D (G $t 'Finish')),
    (G $t 'Duration'), (G $t 'Recurring'), (G $t 'Summary'),
    (G $t 'ConstraintType'), (D (G $t 'ConstraintDate')), (G $t 'Priority')) -join ' | '
}
function Dump {
  for ($i = 1; $i -le $script:p.Tasks.Count; $i++) {
    "  t " + (Line $script:p.Tasks.Item($i))
  }
}
# Run one scenario: build, insert, calculate, save, dump. A failure prints the
# scenario and the reason, then the plan is closed without saving, so the rest
# still run and the transcript never stops on a dialog.
function Scenario($name, [scriptblock]$build) {
  if (@($Only) -notcontains '*' -and @($Only) -notcontains $name) { return }
  try {
    "== $name =="
    NewPlan
    & $build
    $app.CalculateProject() | Out-Null
    Dump
    SaveAs "$name.mpp"
    "  saved $root\$name.mpp"
  } catch {
    "  $name : FAILED " + (Err $_)
  }
  try { while ($app.Projects.Count -gt 0) { $app.FileCloseEx(0) | Out-Null } } catch {}
}

"  (t: ID | Name | OutlineLevel | Start | Finish | Duration | Recurring | Summary | ConstraintType | ConstraintDate | Priority)"

# One scenario per pattern Project offers. Dates are the first nominal range
# values; occurrences are what Project should create, so the reader can check
# the count, the day of each occurrence and the working-time shifts.
Scenario 'daily-every-day' {
  Insert 'Daily every day' 60 ([datetime]'2027-01-04 08:00') ([datetime]'2027-01-06 17:00') 1 3 0 0 0 0 0 0 1 0
}
Scenario 'daily-every-other-workday' {
  # Starts Saturday 2 January: Project's first occurrence is Monday 4 January.
  Insert 'Daily every other workday' 60 ([datetime]'2027-01-02 08:00') ([datetime]'2027-01-15 17:00') 1 3 0 0 0 0 0 0 2 1
}
Scenario 'weekly-mon-wed-fri' {
  Insert 'Weekly Mon/Wed/Fri' 60 ([datetime]'2027-01-02 08:00') ([datetime]'2027-01-15 17:00') 4 3 0 0 0 0 0 42 1 0
}
Scenario 'monthly-15th' {
  Insert 'Monthly 15th' 60 ([datetime]'2027-01-15 08:00') ([datetime]'2027-03-15 17:00') 8 3 1 15 0 0 0 0 1 0
}
Scenario 'monthly-third-monday' {
  Insert 'Monthly third Monday' 60 ([datetime]'2027-01-18 08:00') ([datetime]'2027-03-15 17:00') 8 3 2 0 0 2 3 0 1 0
}
Scenario 'yearly-15-june' {
  Insert 'Yearly 15 June' 60 ([datetime]'2027-06-15 08:00') ([datetime]'2029-06-15 17:00') 16 3 1 15 6 0 0 0 1 0
}
Scenario 'yearly-third-monday-june' {
  Insert 'Yearly third Monday of June' 60 ([datetime]'2027-06-15 08:00') ([datetime]'2029-06-18 17:00') 16 3 2 0 6 2 3 0 1 0
}
"done; plans are in $root"
