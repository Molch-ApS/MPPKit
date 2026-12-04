# Lab recipes for issue #1146 phase 2: Microsoft Project (Project for Microsoft 365
# in the Windows lab, driven through its COM automation) as the oracle for
# MPPKit's custom field formulas. Runs after lib.ps1, which starts Project as
# $app; set $Only first to pick scenarios, for example:
#   "`$Only = 'operators-precedence'" | cat lib.ps1 - lab.ps1 > job.ps1
# Each scenario builds a small plan from scratch (automatic tasks, 480 minutes to
# the day, project start Monday 4 Jan 2027, Standard calendar), puts each formula
# on a custom field with Application.CustomFieldSetFormula and shows what Project
# calculates on every task. CustomFieldSetFormula only stores the text: the field
# calculates only after CustomFieldPropertiesEx turns on Attribute 1, Project's
# pjFieldAttributeFormula, so that call follows every formula. Summary roll-ups
# use the same call with PjSummaryCalc. The plan is saved to
# C:\lab\out\formula1146\<name>.mpp and the transcript prints one line per value:
#   <field> | ID | Name | value
# Dates as yyyy-MM-ddTHH:mm, an empty date as NA, an error as #ERROR. Each
# scenario runs in its own try/catch, so one failure never stops the others.
$Only = '*'
$BF = [Reflection.BindingFlags]
function Named($o, $method, [Collections.Specialized.OrderedDictionary]$a) {
  [System.__ComObject].InvokeMember($method, $BF::InvokeMethod, $null, $o, @($a.Values), $null, $null, [string[]]@($a.Keys))
}
function Err($e) { $m = $e.Exception; while ($m.InnerException) { $m = $m.InnerException }; "$($m.GetType().Name): $($m.Message)" }
# A property that may not be there (Duration1, a blank date, ...).
function G($o, $name) { try { [System.__ComObject].InvokeMember($name, $BF::GetProperty, $null, $o, $null) } catch { $null } }
function D($d) { if ($d -is [datetime]) { return $d.ToString('yyyy-MM-ddTHH:mm') }; if ($null -eq $d) { return '' }; return "$d" }
$root = 'C:\lab\out\formula1146'
$TaskField = 0
$ResourceField = 1
# PjSummaryCalc, as CustomFieldPropertiesEx takes it for a number field:
# pjCalcRollupSum 3, pjCalcRollupAverage 4, pjCalcRollupMax 0,
# pjCalcRollupMin 1 and pjCalcRollupCountAll 2. pjCalcNone is 10.
$None = 10
$Sum = 3; $Average = 4; $Max = 0; $Min = 1; $Count = 2

# The plan each scenario starts from: an empty automatic project on Monday 4 Jan 2027.
function NewPlan {
  $app.FileNew() | Out-Null
  $script:p = $app.Projects.Item($app.Projects.Count)
  $script:p.ProjectStart = [datetime]'2027-01-04'
}
# Add an automatic task; minutes, at 480 to the day, or null for a summary.
function Add($name, $minutes) {
  $t = $script:p.Tasks.Add($name)
  $t.Manual = $false
  if ($null -ne $minutes) { $t.Duration = $minutes }
  $t
}
# A custom field's field constant, from its Project name ("Text1", "Number2").
function FieldID($name, $type = 0) { $app.FieldNameToFieldConstant($name, $type) }
# Put a formula on a custom field. Attribute 1 is pjFieldAttributeFormula;
# without it Project keeps the formula text but never calculates the field.
function SetFormula($name, $formula, $type = 0) {
  $fid = FieldID $name $type
  try {
    Named $app 'CustomFieldSetFormula' ([ordered]@{ FieldID = $fid; Formula = $formula }) | Out-Null
  } catch {
    # A field without the formula attribute can refuse the text; turn the
    # attribute on and try once more before giving up.
    try {
      Named $app 'CustomFieldPropertiesEx' ([ordered]@{ FieldID = $fid; Attribute = 1; SummaryCalc = $None }) | Out-Null
      Named $app 'CustomFieldSetFormula' ([ordered]@{ FieldID = $fid; Formula = $formula }) | Out-Null
    } catch { "  note: formula on $name failed: " + (Err $_); return }
  }
  try {
    Named $app 'CustomFieldPropertiesEx' ([ordered]@{ FieldID = $fid; Attribute = 1; SummaryCalc = $None }) | Out-Null
  } catch { "  note: formula attribute on $name failed: " + (Err $_) }
}
# Set the summary calculation a formula field uses, after SetFormula.
function SetSummary($name, $calc, $type = 0) {
  $fid = FieldID $name $type
  try { Named $app 'CustomFieldPropertiesEx' ([ordered]@{ FieldID = $fid; Attribute = 1; SummaryCalc = $calc }) | Out-Null }
  catch { "  note: summary calculation on $name failed: " + (Err $_) }
}
# Custom field values calculate in automatic mode; -1 is pjAutomatic.
function Calc { $app.Calculation = -1; $app.CalculateProject() | Out-Null }
function SaveAs($file) {
  New-Item -ItemType Directory -Force $root | Out-Null
  Named $app 'FileSaveAs' ([ordered]@{ Name = "$root\$file" }) | Out-Null
}
# One task's value in a custom field: what Project calculated for it.
function Show($t, $field, $formula) {
  $v = G $t $field
  if ($v -is [datetime]) { $v = D $v }
  elseif ($null -eq $v) { $v = 'NA' }
  "  $field | $(G $t 'ID') | $(G $t 'Name') | $v   <= $formula"
}
# Every task's value in one field.
function ShowField($field, $formula) {
  for ($i = 1; $i -le $script:p.Tasks.Count; $i++) { Show $script:p.Tasks.Item($i) $field $formula }
}
# Every resource's value in one field.
function ShowResources($field, $formula) {
  for ($i = 1; $i -le $script:p.Resources.Count; $i++) {
    $r = $script:p.Resources.Item($i)
    $v = G $r $field
    if ($v -is [datetime]) { $v = D $v }
    elseif ($null -eq $v) { $v = 'NA' }
    "  $field | $(G $r 'ID') | $(G $r 'Name') | $v   <= $formula"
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

"  (Field | ID | Name | value <= formula)"

# 1 operators-precedence: the arithmetic, comparison and logical operators, with
# Project's precedence: ^, unary -, * /, \, Mod, + -, &, comparisons, Not, And,
# Or, Xor, Eqv, Imp.
Scenario 'operators-precedence' {
  NewPlan
  $t = Add 'Expr' 480
  SetFormula 'Text1' '1 + 2 * 3'
  SetFormula 'Text2' '(1 + 2) * 3'
  SetFormula 'Text3' '2 ^ 3 ^ 2'
  SetFormula 'Text4' '-2 ^ 2'
  SetFormula 'Text5' '10 \ 3'
  SetFormula 'Text6' '10 Mod 3'
  SetFormula 'Text7' '2 + 3 * 4 ^ 2'
  SetFormula 'Flag1' 'True Or False And False'
  SetFormula 'Flag2' 'Not True And False'
  SetFormula 'Flag3' 'True Xor False Eqv False'
  SetFormula 'Flag4' 'True Eqv False Imp True'
  SetFormula 'Flag5' '1 + 2 = 3'
  SetFormula 'Flag6' '1 < 2 And 2 < 3'
  SetFormula 'Flag7' '1 = 1 And 2 = 2 Or 1 = 2'
  Calc; SaveAs 'operators-precedence.mpp'
  Show $t 'Text1' '1 + 2 * 3'
  Show $t 'Text2' '(1 + 2) * 3'
  Show $t 'Text3' '2 ^ 3 ^ 2'
  Show $t 'Text4' '-2 ^ 2'
  Show $t 'Text5' '10 \ 3'
  Show $t 'Text6' '10 Mod 3'
  Show $t 'Text7' '2 + 3 * 4 ^ 2'
  Show $t 'Flag1' 'True Or False And False'
  Show $t 'Flag2' 'Not True And False'
  Show $t 'Flag3' 'True Xor False Eqv False'
  Show $t 'Flag4' 'True Eqv False Imp True'
  Show $t 'Flag5' '1 + 2 = 3'
  Show $t 'Flag6' '1 < 2 And 2 < 3'
  Show $t 'Flag7' '1 = 1 And 2 = 2 Or 1 = 2'
}

# 2 string-concatenation: & joins text and the numbers beside it.
Scenario 'string-concatenation' {
  NewPlan
  $t = Add 'Alpha' 480
  SetFormula 'Text1' '"a" & "b" & "c"'
  SetFormula 'Text2' '1 + 2 & 3'
  SetFormula 'Text3' '"Task: " & [Name]'
  Calc; SaveAs 'string-concatenation.mpp'
  Show $t 'Text1' '"a" & "b" & "c"'
  Show $t 'Text2' '1 + 2 & 3'
  Show $t 'Text3' '"Task: " & [Name]'
}

# 3 task-fields: the task fields a formula can refer to, including the custom
# values. Baseline fields need a saved baseline and are covered in FormulaTests.
Scenario 'task-fields' {
  NewPlan
  $t = Add 'Alpha' 1200
  $t.PercentComplete = 40
  $t.Text1 = 'Hello'
  $t.Number1 = 3.5
  $t.Date1 = [datetime]'2027-01-04'
  $t.Flag1 = $true
  SetFormula 'Text2' '[Duration]'
  SetFormula 'Text3' '[% Complete]'
  SetFormula 'Text4' '[Name]'
  SetFormula 'Text5' '[Text1]'
  SetFormula 'Text6' '[Number1]'
  SetFormula 'Date2' '[Date1]'
  SetFormula 'Flag2' '[Flag1]'
  SetFormula 'Date3' '[Start]'
  SetFormula 'Date4' '[Finish]'
  SetFormula 'Text7' '[Unique ID]'
  SetFormula 'Text8' '[Outline Level]'
  Calc; SaveAs 'task-fields.mpp'
  Show $t 'Text2' '[Duration]'
  Show $t 'Text3' '[% Complete]'
  Show $t 'Text4' '[Name]'
  Show $t 'Text5' '[Text1]'
  Show $t 'Text6' '[Number1]'
  Show $t 'Date2' '[Date1]'
  Show $t 'Flag2' '[Flag1]'
  Show $t 'Date3' '[Start]'
  Show $t 'Date4' '[Finish]'
  Show $t 'Text7' '[Unique ID]'
  Show $t 'Text8' '[Outline Level]'
}

# 4 field-alias: a renamed field is referred to by its alias in the formula. If
# this Project build does not expose CustomFieldRename the note says so.
Scenario 'field-alias' {
  NewPlan
  $t = Add 'Alpha' 480
  $t.Text1 = 'A-12'
  try { Named $app 'CustomFieldRename' ([ordered]@{ FieldID = (FieldID 'Text1'); NewName = 'Code' }) | Out-Null }
  catch { "  note: CustomFieldRename failed: " + (Err $_) }
  SetFormula 'Text2' '[Code]'
  Calc; SaveAs 'field-alias.mpp'
  Show $t 'Text2' '[Code]'
}

# 5 resource-fields: a resource's own fields and custom values, with the field id
# from FieldNameToFieldConstant(..., pjFieldTypeResource).
Scenario 'resource-fields' {
  NewPlan
  $t = Add 'Work' 480
  $script:p.Resources.Add('Ana') | Out-Null
  $r = $script:p.Resources.Item(1)
  $r.MaxUnits = 0.5
  $r.StandardRate = 80
  $r.OvertimeRate = 120
  $r.CostPerUse = 25
  $r.Group = 'Crew'
  $r.Code = 'R1'
  $r.EmailAddress = 'ana@example.com'
  $r.Text1 = 'Site'
  $r.Number1 = 12
  $t.ResourceNames = 'Ana'
  SetFormula 'Text2' '[Name]' $ResourceField
  SetFormula 'Text3' '[Max Units]' $ResourceField
  SetFormula 'Text4' '[Standard Rate]' $ResourceField
  SetFormula 'Text5' '[Overtime Rate]' $ResourceField
  SetFormula 'Text6' '[Cost Per Use]' $ResourceField
  SetFormula 'Text7' '[Text1]' $ResourceField
  SetFormula 'Text8' '[Number1]' $ResourceField
  SetFormula 'Text9' '[Work]' $ResourceField
  SetFormula 'Text10' '[Cost]' $ResourceField
  Calc; SaveAs 'resource-fields.mpp'
  ShowResources 'Text2' '[Name]'
  ShowResources 'Text3' '[Max Units]'
  ShowResources 'Text4' '[Standard Rate]'
  ShowResources 'Text5' '[Overtime Rate]'
  ShowResources 'Text6' '[Cost Per Use]'
  ShowResources 'Text7' '[Text1]'
  ShowResources 'Text8' '[Number1]'
  ShowResources 'Text9' '[Work]'
  ShowResources 'Text10' '[Cost]'
}

# 6 conversion-functions: CStr, CDbl, CInt, CDate, Val, Str and the type tests.
Scenario 'conversion-functions' {
  NewPlan
  $t = Add 'Values' 480
  $t.Text1 = ''
  $t.Number20 = 2
  $t.Date1 = [datetime]'2027-01-04'
  SetFormula 'Text2' 'CStr(42)'
  SetFormula 'Number1' 'CDbl("3.5")'
  SetFormula 'Number2' 'CInt(2.5)'
  SetFormula 'Number3' 'CInt(3.5)'
  SetFormula 'Date1' 'CDate("January 4, 2027")'
  SetFormula 'Number4' 'Val("12.5 days")'
  SetFormula 'Number5' 'Val("nonsense")'
  SetFormula 'Text3' 'Str(5)'
  SetFormula 'Text4' 'Str(-3)'
  SetFormula 'Text5' 'CStr(1.25)'
  SetFormula 'Flag1' 'IsNull([Number19])'
  SetFormula 'Flag2' 'IsNull([Number20])'
  SetFormula 'Flag3' 'IsNull([Text1])'
  SetFormula 'Flag4' 'IsNumeric([Number20])'
  SetFormula 'Flag5' 'IsNumeric([Text1])'
  SetFormula 'Flag6' 'IsDate([Date1])'
  SetFormula 'Flag7' 'IsDate([Number20])'
  SetFormula 'Flag8' 'IsError(1/0)'
  SetFormula 'Text6' 'CDbl("nonsense")'
  Calc; SaveAs 'conversion-functions.mpp'
  Show $t 'Text2' 'CStr(42)'
  Show $t 'Number2' 'CInt(2.5)'
  Show $t 'Number3' 'CInt(3.5)'
  Show $t 'Date1' 'CDate("January 4, 2027")'
  Show $t 'Number4' 'Val("12.5 days")'
  Show $t 'Number5' 'Val("nonsense")'
  Show $t 'Text3' 'Str(5)'
  Show $t 'Text4' 'Str(-3)'
  Show $t 'Text5' 'CStr(1.25)'
  Show $t 'Flag1' 'IsNull([Number19])'
  Show $t 'Flag2' 'IsNull([Number20])'
  Show $t 'Flag3' 'IsNull([Text1])'
  Show $t 'Flag4' 'IsNumeric([Number20])'
  Show $t 'Flag5' 'IsNumeric([Text1])'
  Show $t 'Flag6' 'IsDate([Date1])'
  Show $t 'Flag7' 'IsDate([Number20])'
  Show $t 'Flag8' 'IsError(1/0)'
  Show $t 'Text6' 'CDbl("nonsense")'
}

# 7 format: Format's common date patterns. Project's formula engine rejected
# the number patterns, so FormulaTests keeps those.
Scenario 'format' {
  NewPlan
  $t = Add 'Format' 480
  SetFormula 'Text4' 'Format(DateValue("January 4, 2027"), "dddd")'
  SetFormula 'Text5' 'Format(DateValue("January 4, 2027"), "ddd")'
  SetFormula 'Text6' 'Format(DateValue("January 4, 2027"), "dd/mm/yyyy")'
  SetFormula 'Text7' 'Format(DateValue("January 4, 2027"), "mmmm d, yyyy")'
  SetFormula 'Text8' 'Format(DateValue("January 4, 2027"), "q")'
  Calc; SaveAs 'format.mpp'
  Show $t 'Text4' 'Format(DateValue("January 4, 2027"), "dddd")'
  Show $t 'Text5' 'Format(DateValue("January 4, 2027"), "ddd")'
  Show $t 'Text6' 'Format(DateValue("January 4, 2027"), "dd/mm/yyyy")'
  Show $t 'Text7' 'Format(DateValue("January 4, 2027"), "mmmm d, yyyy")'
  Show $t 'Text8' 'Format(DateValue("January 4, 2027"), "q")'
}

# 8 math-functions: Abs, Int, Fix, Round, Sgn, Sqr, Exp, Log and the two errors.
Scenario 'math-functions' {
  NewPlan
  $t = Add 'Math' 480
  SetFormula 'Number1' 'Abs(-5)'
  SetFormula 'Number2' 'Int(-1.5)'
  SetFormula 'Number3' 'Fix(-1.5)'
  SetFormula 'Number4' 'Round(2.5)'
  SetFormula 'Number5' 'Round(3.5)'
  SetFormula 'Number6' 'Int(1.2345 * 100 + 0.5) / 100'
  SetFormula 'Number7' 'Sgn(-3)'
  SetFormula 'Number8' 'Sgn(0)'
  SetFormula 'Number9' 'Sgn(3)'
  SetFormula 'Number10' 'Sqr(9)'
  SetFormula 'Number11' 'Exp(0)'
  SetFormula 'Number12' 'Log(1)'
  SetFormula 'Text1' 'Sqr(-1)'
  SetFormula 'Text2' 'Log(0)'
  Calc; SaveAs 'math-functions.mpp'
  Show $t 'Number1' 'Abs(-5)'
  Show $t 'Number2' 'Int(-1.5)'
  Show $t 'Number3' 'Fix(-1.5)'
  Show $t 'Number4' 'Round(2.5)'
  Show $t 'Number5' 'Round(3.5)'
  Show $t 'Number6' 'Int(1.2345 * 100 + 0.5) / 100'
  Show $t 'Number7' 'Sgn(-3)'
  Show $t 'Number8' 'Sgn(0)'
  Show $t 'Number9' 'Sgn(3)'
  Show $t 'Number10' 'Sqr(9)'
  Show $t 'Number11' 'Exp(0)'
  Show $t 'Number12' 'Log(1)'
  Show $t 'Text1' 'Sqr(-1)'
  Show $t 'Text2' 'Log(0)'
}

# 9 string-functions: Len, Left, Right, Mid, InStr, LCase, UCase and the trims.
Scenario 'string-functions' {
  NewPlan
  $t = Add 'String' 480
  SetFormula 'Text1' 'Len("hello")'
  SetFormula 'Text2' 'Left("abcdef", 3)'
  SetFormula 'Text3' 'Right("abcdef", 3)'
  SetFormula 'Text4' 'Mid("abcdef", 2, 3)'
  SetFormula 'Text5' 'Mid("abcdef", 4)'
  SetFormula 'Number1' 'InStr("abcdef", "cd")'
  SetFormula 'Number2' 'InStr(Mid("abcdef", 3), "c") + 2'
  SetFormula 'Number3' 'InStr("abcdef", "zz")'
  SetFormula 'Text6' 'LCase("ABC")'
  SetFormula 'Text7' 'UCase("abc")'
  SetFormula 'Text8' 'Trim("  ab  ")'
  SetFormula 'Text9' 'LTrim("  ab  ")'
  SetFormula 'Text10' 'RTrim("  ab  ")'
  SetFormula 'Number4' 'Len(Left("abcdef", 2) & Right("abcdef", 2))'
  Calc; SaveAs 'string-functions.mpp'
  Show $t 'Text1' 'Len("hello")'
  Show $t 'Text2' 'Left("abcdef", 3)'
  Show $t 'Text3' 'Right("abcdef", 3)'
  Show $t 'Text4' 'Mid("abcdef", 2, 3)'
  Show $t 'Text5' 'Mid("abcdef", 4)'
  Show $t 'Number1' 'InStr("abcdef", "cd")'
  Show $t 'Number2' 'InStr(Mid("abcdef", 3), "c") + 2'
  Show $t 'Number3' 'InStr("abcdef", "zz")'
  Show $t 'Text6' 'LCase("ABC")'
  Show $t 'Text7' 'UCase("abc")'
  Show $t 'Text8' 'Trim("  ab  ")'
  Show $t 'Text9' 'LTrim("  ab  ")'
  Show $t 'Text10' 'RTrim("  ab  ")'
  Show $t 'Number4' 'Len(Left("abcdef", 2) & Right("abcdef", 2))'
}

# 10 program-flow: Switch, including the choices IIf and Choose would make.
# Project's engine rejected IIf and Choose in the first run, so FormulaTests
# keeps their direct coverage.
Scenario 'program-flow' {
  NewPlan
  $t = Add 'Flow' 480
  SetFormula 'Text1' 'Switch(1 = 1, "yes", True, "no")'
  SetFormula 'Text2' 'Switch(1 = 2, "yes", True, "no")'
  SetFormula 'Text3' 'Switch(False, "a", True, "b", True, "c")'
  SetFormula 'Text4' 'Switch(2 = 1, "a", 2 = 2, "b", True, "c")'
  SetFormula 'Text5' 'Switch(9 = 1, "a", 9 = 2, "b", True, "")'
  Calc; SaveAs 'program-flow.mpp'
  Show $t 'Text1' 'Switch(1 = 1, "yes", True, "no")'
  Show $t 'Text2' 'Switch(1 = 2, "yes", True, "no")'
  Show $t 'Text3' 'Switch(False, "a", True, "b", True, "c")'
  Show $t 'Text4' 'Switch(2 = 1, "a", 2 = 2, "b", True, "c")'
  Show $t 'Text5' 'Switch(9 = 1, "a", 9 = 2, "b", True, "")'
}

# 11 date-functions: components, construction, adding and subtracting, and the
# VBA rule that a date plus a number moves by days.
Scenario 'date-functions' {
  NewPlan
  $t = Add 'Dates' 480
  $t.ConstraintType = 2
  $t.ConstraintDate = [datetime]'2027-01-04 08:30'
  SetFormula 'Number1' 'Year(DateValue("January 4, 2027"))'
  SetFormula 'Number2' 'Month(DateValue("January 4, 2027"))'
  SetFormula 'Number3' 'Day(DateValue("January 4, 2027"))'
  SetFormula 'Number4' 'Weekday(DateValue("January 4, 2027"))'
  SetFormula 'Date1' 'DateValue("January 4, 2027")'
  SetFormula 'Date2' 'DateValue("January 4, 2027")'
  SetFormula 'Date3' 'DateAdd("d", 7, DateValue("January 4, 2027"))'
  SetFormula 'Date4' 'DateAdd("m", 1, DateValue("January 31, 2027"))'
  SetFormula 'Number5' 'DateDiff("d", DateValue("January 1, 2027"), DateValue("January 11, 2027"))'
  SetFormula 'Number6' 'DateDiff("m", DateValue("January 31, 2027"), DateValue("March 1, 2027"))'
  SetFormula 'Number7' 'DatePart("q", DateValue("April 15, 2027"))'
  SetFormula 'Number8' 'DatePart("d", DateValue("April 15, 2027"))'
  SetFormula 'Date5' 'DateValue("January 4, 2027") + 7'
  SetFormula 'Date6' 'DateValue("January 11, 2027") - 7'
  SetFormula 'Number9' 'DateValue("January 11, 2027") - DateValue("January 4, 2027")'
  SetFormula 'Flag1' 'DateValue("January 4, 2027") < DateValue("January 5, 2027")'
  SetFormula 'Date7' 'DateAdd("h", 2, DateValue("January 4, 2027") + 8/24)'
  SetFormula 'Number10' 'Hour([Start])'
  SetFormula 'Number11' 'Minute([Start])'
  Calc; SaveAs 'date-functions.mpp'
  Show $t 'Number1' 'Year(DateValue("January 4, 2027"))'
  Show $t 'Number2' 'Month(DateValue("January 4, 2027"))'
  Show $t 'Number3' 'Day(DateValue("January 4, 2027"))'
  Show $t 'Number4' 'Weekday(DateValue("January 4, 2027"))'
  Show $t 'Date1' 'DateValue("January 4, 2027")'
  Show $t 'Date2' 'DateValue("January 4, 2027")'
  Show $t 'Date3' 'DateAdd("d", 7, DateValue("January 4, 2027"))'
  Show $t 'Date4' 'DateAdd("m", 1, DateValue("January 31, 2027"))'
  Show $t 'Number5' 'DateDiff("d", DateValue("January 1, 2027"), DateValue("January 11, 2027"))'
  Show $t 'Number6' 'DateDiff("m", DateValue("January 31, 2027"), DateValue("March 1, 2027"))'
  Show $t 'Number7' 'DatePart("q", DateValue("April 15, 2027"))'
  Show $t 'Number8' 'DatePart("d", DateValue("April 15, 2027"))'
  Show $t 'Date5' 'DateValue("January 4, 2027") + 7'
  Show $t 'Date6' 'DateValue("January 11, 2027") - 7'
  Show $t 'Number9' 'DateValue("January 11, 2027") - DateValue("January 4, 2027")'
  Show $t 'Flag1' 'DateValue("January 4, 2027") < DateValue("January 5, 2027")'
  Show $t 'Date7' 'DateAdd("h", 2, DateValue("January 4, 2027") + 8/24)'
  Show $t 'Number10' 'Hour([Start])'
  Show $t 'Number11' 'Minute([Start])'
}

# 12 now-date: Date and Now (the values depend on the lab's clock).
Scenario 'now-date' {
  NewPlan
  $t = Add 'Now' 480
  SetFormula 'Date1' 'Date()'
  SetFormula 'Date2' 'Now()'
  SetFormula 'Number1' 'Year(Date())'
  Calc; SaveAs 'now-date.mpp'
  Show $t 'Date1' 'Date()'
  Show $t 'Date2' 'Now()'
  Show $t 'Number1' 'Year(Date())'
}

# 13 proj-date-add-sub: working-time addition and subtraction on the Standard
# calendar, across lunch and the weekend.
Scenario 'proj-date-add-sub' {
  NewPlan
  $t = Add 'Working time' 480
  SetFormula 'Date1' 'ProjDateAdd(DateValue("January 4, 2027") + 8/24, 480)'
  SetFormula 'Date2' 'ProjDateAdd(DateValue("January 4, 2027") + 8/24, 540)'
  SetFormula 'Date3' 'ProjDateAdd(DateValue("January 8, 2027") + 16/24, 120)'
  SetFormula 'Date4' 'ProjDateSub(DateValue("January 4, 2027") + 8/24, 60)'
  SetFormula 'Date5' 'ProjDateAdd(DateValue("January 8, 2027") + 16/24, 120, "Standard")'
  SetFormula 'Text1' 'ProjDateAdd(DateValue("January 4, 2027") + 8/24, 60, "No such calendar")'
  Calc; SaveAs 'proj-date-add-sub.mpp'
  Show $t 'Date1' 'ProjDateAdd(Mon 4 Jan 08:00, 480)'
  Show $t 'Date2' 'ProjDateAdd(Mon 4 Jan 08:00, 540)'
  Show $t 'Date3' 'ProjDateAdd(Fri 8 Jan 16:00, 120)'
  Show $t 'Date4' 'ProjDateSub(Mon 4 Jan 08:00, 60)'
  Show $t 'Date5' 'ProjDateAdd(Fri 8 Jan 16:00, 120, "Standard")'
  Show $t 'Text1' 'ProjDateAdd(..., 60, "No such calendar")'
}

# 14 proj-date-diff: working minutes between dates, so a weekend holds none.
Scenario 'proj-date-diff' {
  NewPlan
  $t = Add 'Working difference' 480
  SetFormula 'Number1' 'ProjDateDiff(DateValue("January 8, 2027") + 15/24, DateValue("January 11, 2027") + 10/24)'
  SetFormula 'Number2' 'ProjDateDiff(DateValue("January 9, 2027") + 8/24, DateValue("January 10, 2027") + 17/24)'
  SetFormula 'Number3' 'ProjDateDiff(DateValue("January 11, 2027") + 10/24, DateValue("January 8, 2027") + 15/24)'
  Calc; SaveAs 'proj-date-diff.mpp'
  Show $t 'Number1' 'ProjDateDiff(Fri 15:00, Mon 10:00)'
  Show $t 'Number2' 'ProjDateDiff(Sat 08:00, Sun 17:00)'
  Show $t 'Number3' 'ProjDateDiff(Mon 10:00, Fri 15:00)'
}

# 15 duration-functions: durations are minutes; ProjDur* converts to the plan's
# units. ProjDurFormat is not one of Project's formula functions.
Scenario 'duration-functions' {
  NewPlan
  $t = Add 'Two days' 960
  SetFormula 'Number1' 'ProjDurValue([Duration])'
  SetFormula 'Number2' 'ProjDurValue("3d")'
  SetFormula 'Number3' 'ProjDurValue("4h")'
  SetFormula 'Number4' 'ProjDurConv([Duration], "h")'
  SetFormula 'Number5' 'ProjDurConv([Duration], "d")'
  SetFormula 'Number6' 'ProjDurConv([Duration], "m")'
  SetFormula 'Number7' '[Duration] / 480'
  Calc; SaveAs 'duration-functions.mpp'
  Show $t 'Number1' 'ProjDurValue([Duration])'
  Show $t 'Number2' 'ProjDurValue("3d")'
  Show $t 'Number3' 'ProjDurValue("4h")'
  Show $t 'Number4' 'ProjDurConv([Duration], "h")'
  Show $t 'Number5' 'ProjDurConv([Duration], "d")'
  Show $t 'Number6' 'ProjDurConv([Duration], "m")'
  Show $t 'Number7' '[Duration] / 480'
}

# 16 null-na: an empty date is NA, an empty number 0, a flag No; the arithmetic
# errors are #ERROR. An empty formula cannot be set through COM, so that case is
# covered by FormulaTests only.
Scenario 'null-na' {
  NewPlan
  $t = Add 'Nulls' 480
  $t.Text1 = ''
  $t.Date1 = [datetime]'2027-01-04'
  SetFormula 'Date2' '[Date9]'
  SetFormula 'Text2' 'IIf(IsNull([Date9]), "NA", "set")'
  SetFormula 'Number1' '[Number9] + 1'
  SetFormula 'Text3' 'CStr([Number9])'
  SetFormula 'Flag1' '[Flag9]'
  SetFormula 'Text4' '1 / 0'
  SetFormula 'Text5' '1 \ 0'
  SetFormula 'Text6' '1 Mod 0'
  SetFormula 'Text7' '"abc" * 2'
  SetFormula 'Text8' 'Year([Date9])'
  SetFormula 'Text9' '[No Such Field]'
  SetFormula 'Text10' 'NoSuchFunction(1)'
  SetFormula 'Text11' '1 +'
  Calc; SaveAs 'null-na.mpp'
  Show $t 'Date2' '[Date9]'
  Show $t 'Text2' 'IIf(IsNull([Date9]), "NA", "set")'
  Show $t 'Number1' '[Number9] + 1'
  Show $t 'Text3' 'CStr([Number9])'
  Show $t 'Flag1' '[Flag9]'
  Show $t 'Text4' '1 / 0'
  Show $t 'Text5' '1 \ 0'
  Show $t 'Text6' '1 Mod 0'
  Show $t 'Text7' '"abc" * 2'
  Show $t 'Text8' 'Year([Date9])'
  Show $t 'Text9' '[No Such Field]'
  Show $t 'Text10' 'NoSuchFunction(1)'
  Show $t 'Text11' '1 +'
}

# 17 summary-rollups: a summary formula field set to Sum, Max, Min, Average and
# Count. Number2 holds the formula [Number1] so Number1 can carry the input.
Scenario 'summary-rollups' {
  NewPlan
  $s = Add 'Summary' $null
  $a = Add 'A' 480; $a.OutlineLevel = 2; $a.Number1 = 10
  $ss = Add 'Child summary' $null; $ss.OutlineLevel = 2
  $b = Add 'B' 480; $b.OutlineLevel = 3; $b.Number1 = 20
  $c = Add 'C' 480; $c.OutlineLevel = 3; $c.Number1 = 30
  SetFormula 'Number2' '[Number1]'
  foreach ($calc in @(@('Sum', $Sum), @('Max', $Max), @('Min', $Min), @('Average', $Average), @('Count', $Count))) {
    SetSummary 'Number2' $calc[1]
    Calc; SaveAs "summary-rollups-$($calc[0]).mpp"
    "  -- $($calc[0]) --"
    ShowField 'Number2' "[Number1] rolled up as $($calc[0])"
  }
}

# 18 indicator-values: the values the graphical-indicator tests compare. The
# indicator rules themselves are set in Project's Graphical Indicators dialog,
# not by a formula, so FormulaTests is where their ids are asserted; this
# scenario gives the oracle values for a rule such as "less than 0", "is within
# 0 and 10", "greater than 10".
Scenario 'indicator-values' {
  NewPlan
  $a = Add 'Low' 480; $a.Number1 = -5
  $b = Add 'Inside' 480; $b.Number1 = 5
  $c = Add 'Edge' 480; $c.Number1 = 10
  $d = Add 'High' 480; $d.Number1 = 11
  SetFormula 'Number2' '[Number1]'
  Calc; SaveAs 'indicator-values.mpp'
  ShowField 'Number2' '[Number1]'
  "  -- text criteria: Done / Urgent work / Waiting / On hold --"
  $a.Text1 = 'Done'; $b.Text1 = 'Urgent work'; $c.Text1 = 'Waiting'; $d.Text1 = 'On hold'
  SetFormula 'Text2' '[Text1]'
  Calc; SaveAs 'indicator-values.mpp'
  ShowField 'Text2' '[Text1]'
}

# Close any plan still open and leave Project running (no Quit), as the example
# closes its plans; the transcript ends here.
try { while ($app.Projects.Count -gt 0) { $app.FileCloseEx(0) | Out-Null } } catch {}
Stop-Transcript | Out-Null
