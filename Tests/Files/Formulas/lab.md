# Formula lab: which scenario checks which test

`lab.ps1` runs after `lib.ps1` (which starts Project as `$app`) and uses Microsoft
Project for Microsoft 365 as the oracle for the custom-field formula language
(roadmap #1146, phase 2). Every scenario builds its own plan from scratch:
automatic tasks, 480 minutes to the day, project start Monday 4 Jan 2027, the
Standard calendar. Each formula is put on a custom field with
`Application.CustomFieldSetFormula`, and every value Project calculates is
printed with its task (or resource) so it can be compared with
`Tests/MPP14Tests/FormulaTests.swift` and `Tests/MPP14Tests/FormulaLabTests.swift`.
`CustomFieldSetFormula` only stores the formula text. Project calculates a
custom field only after `Application.CustomFieldPropertiesEx` turns on
`Attribute = 1` (`pjFieldAttributeFormula`), so `SetFormula` makes that call
after every formula. Summary scenarios use the same call with `SummaryCalc`,
because Project only rolls a formula up to summary rows when the field is told
to.

| Scenario | FormulaTests method(s) |
|---|---|
| `operators-precedence` | `testArithmeticPrecedence`, `testLogicalAndComparisonPrecedence`, `testBitwiseStyleOperatorsUseProjectBooleans` |
| `string-concatenation` | `testStringConcatenation` |
| `task-fields` | `testTaskFieldReferences`, `FormulaLabTests.testTaskFields` (the Baseline fields are covered by the unit test only; see below) |
| `field-alias` | `testRenamedFieldIsFoundByItsAlias` |
| `resource-fields` | `testResourceFieldReferences` |
| `conversion-functions` | `testConversionFunctions`, `testIsNullIsNumericAndIsDate` |
| `format` | `testFormatDatesAndNumbers` |
| `math-functions` | `testMathFunctions` |
| `string-functions` | `testStringFunctions` |
| `program-flow` | `testProgramFlowFunctions` |
| `date-functions` | `testDateComponentsAndConstruction`, `testDateArithmeticUsesDays` |
| `now-date` | `testNowAndDateReturnDates` (values depend on the lab clock) |
| `proj-date-add-sub` | `testProjDateAddAndSubUseWorkingTime` |
| `proj-date-diff` | `testProjDateDiffCountsWorkingTimeAcrossWeekend` |
| `duration-functions` | `testDurationFunctions` |
| `null-na` | `testNullAndNAHandling`, `testDivisionByZeroAndTypeErrorsAreERROR`, `testUnknownFieldAndFunctionAreErrors` |
| `summary-rollups` | `testSummaryRollUps` (Sum, Max, Min, Average, Count All, on a summary with a child summary) |
| `indicator-values` | `testIndicatorTestsAndFirstMatch`, `testTextIndicatorTests`, `testEveryIndicatorTest` (the values the rules compare; the rule ids are checked in `FormulaTests`) |

## What each scenario is for

- **operators-precedence** prints the arithmetic results next to the logical
  ones, because precedence is the part most easily got wrong: `^` before the
  unary minus, `*`/`/` before `\`, `\` before `Mod`, `Mod` before `+`/`-`,
  `&` after addition, comparisons after concatenation, then `Not`, `And`,
  `Or`, `Xor`, `Eqv`, `Imp`.
- **string-concatenation** uses `&` with numbers and with `[Name]`; `1 + 2 & 3`
  checks that addition binds before concatenation.
- **task-fields** gives a task a duration, custom values and a date, and prints
  the formula result in task fields. `[% Complete]` is Project's field name;
  `Percent Complete` is not. `[Start]` and `[Finish]` show the wall-clock dates
  Project calculated. `[Work]`/`[Cost]` need an assignment and are in
  **resource-fields**; the baseline fields need a saved baseline.
- **field-alias** renames `Text1` to `Code` and refers to `[Code]`. If a Project
  build does not expose `CustomFieldRename` through COM, the scenario prints a
  note and the alias test remains the unit test.
- **resource-fields** prints resource formulas with the resource id, so the
  field ids from `FieldNameToFieldConstant` and the resource-side values can be
  checked together.
- **conversion-functions** puts `Number20` and `Text1` in the plan as inputs and
  sets the `IsNull`, `IsNumeric` and `IsDate` formulas against those, never
  against the formula field itself.
- **format** covers the date patterns (`dddd`, `ddd`, `dd/mm/yyyy`,
  `mmmm d, yyyy`, `q`). Project's formula engine rejected the number patterns
  (`#,##0.00`, `0.0%`, `000`, `Standard`, `Fixed`), so `FormulaTests` keeps
  those; the lab no longer sets them.
- **date-functions** uses `DateValue` and `DateAdd` rather than date literals,
  so the project's regional date order cannot change the recipe. (The previous
  run's `#1/4/2027#` became 1 April in the lab's Danish locale.)
- **proj-date-add-sub** and **proj-date-diff** run on the Standard calendar, so
  the weekend and the lunch break are Project's, not the engine's. The values
  are the ones `WorkingTime` in `Sources/MPPModel/WorkingTime.swift` gives.
- **duration-functions** checks that a duration is minutes in a formula and that
  `ProjDurConv` and `ProjDurValue` use the plan's 480-minute day. `ProjDurFormat`
  is not one of Project's formula functions, so it is no longer in the lab.
- **null-na** shows a blank date as `NA`, a blank number contributing 0, an
  unset flag as No, and `1 / 0`, `1 \ 0`, `1 Mod 0`, a non-numeric multiplication,
  `Year` of an empty date, an unknown field, an unknown function and a broken
  expression as `#ERROR`. An empty formula cannot be set through
  `CustomFieldSetFormula` (it clears the formula instead), so
  `testEmptyFormulaIsAnError` is a unit test only.
- **summary-rollups** builds a summary with a child summary and three leaves,
  puts `[Number1]` on `Number2`, and sets `Number2`'s `SummaryCalc` to Sum,
  Max, Min, Average and Count All in turn. The `PjSummaryCalc` values are not the
  1...5 the first run assumed: Sum is 3, Average 4, Max 0, Min 1 and Count All 2.
  The first run's "Average" file used 2, so it holds Count All: 4 on the top
  summary and 2 on the child summary. `FormulaLabTests.testSummaryCountAllMatchesProject`
  checks that value; the other summary scenarios run after the next lab.
- **indicator-values** prints candidate values (-5, 5, 10, 11) and the text
  candidates used by the graphical-indicator tests. Project's indicator rules
  live in the field's Graphical Indicators dialog, not in the formula, so the
  lab cannot read back an indicator id from a formula. The rules and the
  first-match order are asserted in `FormulaTests`; this scenario is the oracle
  for the values the rules receive. The plan is saved again after the text
  criteria are set, so the second half is in the file as well.

## Left out of the lab, and why

- **Baseline fields** (`[Baseline Start]`, `[Baseline Finish]`,
  `[Baseline Duration]`, `[Baseline Work]`, `[Baseline Cost]`) need a baseline
  saved through Project's Set Baseline, which is a scheduler recipe rather than
  a formula one. `testTaskFieldReferences` covers their mapping from
  `ProjectTask.baselines`.
- **Graphical indicator ids** are a field property, not a formula value; see
  **indicator-values** above.
- **`Now` and `Date`** cannot have a fixed expected value; the scenario prints
  what the lab clock gives.
- **Resource `[Work]` and `[Cost]`** are printed at resource level; Project
  derives them from assignments, which the scenario creates through
  `ResourceNames`.

## Changes after the first run

The first run printed 27 `note: formula ... failed` lines and left the formula
fields empty; only the Count All summary rows in the file named
`summary-rollups-Average` had values. The causes, and what changed in
`lab.ps1`:

- `CustomFieldProperties` does not exist in Project's object model; the method
  is `CustomFieldPropertiesEx`. It also never turned on Attribute 1, so the
  formulas were stored but not calculated. `SetFormula` now calls
  `CustomFieldPropertiesEx` after the formula (and retries after enabling the
  attribute if `CustomFieldSetFormula` first refuses the text).
- `PjSummaryCalc` was numbered wrong: Sum is 3, Average 4, Max 0, Min 1 and
  Count All 2, not 1...5.
- `[Percent Complete]` is not Project's field name; it is `[% Complete]`.
- Date literals such as `#1/4/2027#` follow the machine's date order; on the
  lab's Danish locale that was 1 April. The script now uses
  `DateValue("January 4, 2027")`.
- Project's engine rejected the first run's `IIf` and `Choose` forms,
  `DateSerial`, number `Format`, two-argument `Round` and three-argument
  `InStr`. The lab now uses `Switch`, `DateValue`, `Int(...) / 100` and
  `InStr(Mid(...), ...)`; `FormulaTests` keeps the direct coverage of the
  rejected forms.
- `ProjDurFormat` is not a Project formula function and is no longer in the
  lab or in `Formula.swift`.
- The indicator plan is saved again after the text criteria are set.

## Constants used by the script

`SetFormula` uses `FieldNameToFieldConstant(name, 0)` for task fields and
`FieldNameToFieldConstant(name, 1)` for resource fields, then
`CustomFieldPropertiesEx` with `Attribute = 1` (`pjFieldAttributeFormula`) and
`SummaryCalc = 10` (`pjCalcNone`). `SetSummary` calls the same method with the
field's `PjSummaryCalc`: Sum 3, Average 4, Max 0, Min 1 and Count All 2. The
method is `CustomFieldPropertiesEx`; Project's object model has no
`CustomFieldProperties`. Values outside a number field (And and Or for flags)
share 0 and 1 with Max and Min, which is why the number-field values above are
the ones to use here.
