# Sure web app — saved views, budgets and funds

Product requirements • Draft 1 • 26 December 2026 • For review before implementation

**Goal.** A household can answer three questions from a phone or desktop. How much have I spent or contributed? How much of my chosen income have I assigned? How much can I spend today after earlier commitments?

**Scope.** Extend the existing Sure web app and installed PWA. Keep the existing Rails application, accounts, transaction history, identity and sharing model. No separate mobile client, automatic bank transfers, new bank integrations, or changes to the Flutter client are planned. This document proposes product behavior. It does not authorize implementation, migration, publishing or deployment.

**Decision key.** Confirmed items reflect the discussion. Proposed defaults make the design testable and remain open to revision. P0 is the first usable release, P1 completes recurring planning, P2 adds advanced controls. References [U1–U10](#upstream-map) identify reusable code at the inspected revision. They describe source inspection, not a live test or a guarantee about a particular installation.

## 1. Product decisions

| Confirmed | Consequence for the product |
|---|---|
| A view can combine unrelated categories | A single Germany Living Costs view can include Rent, Groceries, Health Insurance and Transportation without moving categories. |
| A parent amount is a ceiling for allocations | Assigning €600 to Home consumes €600 of Needs. The parent stays at €1,000. |
| Actual spending can exceed a child allocation | Home can be red while Needs remains within its limit. Recording a purchase is never blocked. |
| Income comes from user-selected categories | A salary-only plan ignores rewards and bonuses. All income still appears in reports. |
| Fixed and percentage amounts coexist | Salary increases can raise Needs while rent stays fixed. |
| Irregular income is unallocated by default | Advanced rules can distribute bonuses, rewards or other sources separately. |
| Monthly plans repeat and can change on a chosen date | A February raise does not rewrite January. A one-month exception does not change March. |
| Unused travel money accumulates | June shows the available balance, including earlier savings, independently of June’s allocation. |
| The web app is primary | Every core task must work in the installed web app, including editing on a narrow phone screen. |

**Proposed additions** include custom income calculation methods, optional deficit carry, caps, a Funds overview, a free-to-spend estimate, and more than two category levels. These are separately releasable. The wider ideas from early brainstorming, including financial simulations, shared expense settlement, receipt scanning, tax tools, investment analytics, AI planning and FIRE projections, remain outside this release.

## 2. Saved views — P0

**User journey.** Open Views → New view. Name it, select categories and a period, inspect matching transactions and the total, then save. Reopening it next month uses current data. Pin the view to the dashboard or open it directly from navigation.

| ID | Requirement |
|---|---|
| V1 | Create, name, edit, duplicate, reorder, pin, unpin and delete a view. Deleting a view never deletes transactions. Views are private by default and have stable links that enforce ownership. |
| V2 | Choose one or many categories, including unrelated branches. Allow inclusion, exclusion and an explicit include-descendants option. Also support account, tag, description text, income, expense, transfer and investment contribution filters. Show a plain-language filter summary and result preview. |
| V3 | Offer rolling 30 and 90 days, trailing 12 months, year to date, all time and an inclusive custom date range. Rolling periods end today in the household time zone. Last 30 days includes today and the prior 29 dates. Fixed dates stay fixed. A temporary period change does not overwrite the saved default until explicitly saved. |
| V4 | Display a clearly named total, transaction count, average, trend, category breakdown and matching entries. Open any data point to inspect its transactions. Show the previous comparable period and percentage change where meaningful. Hide comparisons for all time or an unavailable baseline. Never divide by zero. |
| V5 | Offer distinct measures for net spending, income and contributions. Show separate totals when selected types cannot be added meaningfully. A contribution measures money added, excluding market gains. Never silently change the ledger classification when saving a view. |
| V6 | When a corresponding budget exists, compare actual spending with the sum of applicable historical allocations. Show budget utilization and variance. Separate rollover from new allocations. If a filter covers only part of a budget, label the comparison as partial or suppress it. |
| V7 | Saving a view stores its definition. A matching import, edit, deletion or recategorization refreshes the result. If a referenced account becomes inaccessible, stop counting it immediately and show a generic scope-change notice. A deleted filter must never silently widen to all transactions. |

**Proposed counting rules.** Combine alternatives within a filter with OR, different filters with AND, and apply exclusions last. Deduplicate matching category paths. Sum only matching parts of split purchases and count the original purchase once. Net recognized refunds against spending using Sure’s reporting conventions. Count one qualifying side of a linked investment transfer. Show unlinked or ambiguous entries for review. Respect report exclusions and currency conversion rules. Label missing exchange rates and incomplete totals. Show monthly averages across complete calendar months, including zero-spend months, and omit that average when no complete month exists.

**Examples.** Home with a rolling 90-day period shows net home expenses. Investments with all time shows cumulative contributions and monthly inflows. Selecting both Needs and Home never doubles Home. A pinned card opens the full view with identical filters, dates and total.

## 3. Parent and child budgets — P0

**User journey.** Set Needs to €1,000. Expand it, reserve €600 for Home and €100 each for Groceries, Transport and Electricity. See €100 still available to assign. Collapse the group to see one summary row.

| ID | Requirement |
|---|---|
| B1 | Support a parent-only shared pool, partial allocation and full allocation in the same plan. Each child either shares the pool or receives an explicit amount. Distinguish shared from explicitly assigned zero. |
| B2 | Only roots consume the plan total. Each assigned child consumes its immediate parent’s allocation exactly once. Editing a child never silently increases its parent. Direct parent purchases and shared-child purchases consume the shared pool. |
| B3 | Show planned, spent, carried forward and remaining separately. A parent includes direct spending and all descendant spending once. Identify child overruns in text and color. The collapsed parent indicates an overrun below it without marking the parent itself over budget unless its own total is exceeded. |
| B4 | If manual assignments exceed a ceiling, preview the excess and offer to reduce another assignment, explicitly raise the ceiling if funded, or cancel. Do not silently rebalance. If actual spending exceeds a limit, accept the transaction and show the shortfall. |
| B5 | Allow deliberate reallocations with a before/after preview. Moving €50 from one sibling to another leaves the parent unchanged. Never move a reserved fund balance automatically to cover an overrun. |
| B6 | Initially support Sure’s existing parent and child levels. P2 extends the same rules to Needs → Home → Rent and deeper approved levels. Reject cycles. Preserve historical paths when categories move. |

### Worked allocation and spending test

| Row | Assigned | Spent | Remaining |
|---|---:|---:|---:|
| Needs | €1,000 | €650 | €350 |
| ↳ Home | €600 | €650 | −€50 |
| ↳ Groceries | €100 | €0 | €100 |
| ↳ Transport | €100 | €0 | €100 |
| ↳ Electricity | €100 | €0 | €100 |
| ↳ Unassigned within Needs | €100 | — | — |

The €100 is **unassigned in the plan**. Only €50 remains after covering the €50 overrun and protecting the €300 still promised to siblings. Show both figures with distinct labels. Do not imply that €400 remains spendable. Assigning the final €100 would fully allocate the plan and expose a €50 funding shortfall given the actual overrun.

## 4. Income and allocation rules — P0 core, P1 advanced

**User journey.** Choose Salary as the income source. Preview which deposits qualify, then set Needs to 50%, Wants to 30% and Savings to 20%. A salary increase changes the percentage amounts. A reward does not change them.

| ID | Requirement |
|---|---|
| I1 | Select all eligible income, selected categories, or all except selected categories. Reuse view filters for descendants, accounts, tags and descriptions. Show included and excluded deposits with reasons. The default setup asks the user to confirm regular income categories. Never guess based only on deposit size. |
| I2 | Keep total income, selected income, assigned income and unallocated income distinct. Show unallocated income on the dashboard with a manual assignment action. Separate unassigned regular income from income outside the rules. Transfers, borrowing proceeds and expense refunds must not become salary merely because cash arrived. |
| I3 | Support fixed amounts and percentages at every funded level. Root percentages use the selected income base. Nested percentages use the immediate parent’s new allocation, excluding rollover. Display the denominator next to each percentage. |
| I4 | Support actual current-period income and fixed expected income. P1 adds previous period, rolling 3/6/12 complete periods and expected income until actual pay arrives. Label estimates and distinguish them from received cash. Never add forecast and actual amounts for the same payment. |
| I5 | P1 allows separate ordered rules for different sources. Preview overlaps. Each eligible income amount is assigned to one rule only. A matching rule may divide it across multiple destinations. Unused portions remain unallocated. Editing a rule shows which deposits would move. |
| I6 | Allow less than 100% allocation. Reject manual allocations over the available base. If a lower salary makes existing fixed amounts unaffordable, retain the commitments, flag the gap and offer review. Never silently cut rent or alter posted transactions. |
| I7 | Calculate in the budget currency using decimal amounts. Proposed rounding distributes leftover cents by largest fractional remainder with a stable tie break. Intentional unallocated shares remain unallocated. Always reconcile to the cent. |

### Salary-only acceptance example

Salary €3,000, Freelance €500, Rewards €50, Dividends €100 and Cashback €30 give €3,680 total income. Salary alone provides €3,000 for the plan. The other €680 remains unallocated.

| Allocation | Salary €3,000 | Salary €4,000 |
|---|---:|---:|
| Needs, 50% | €1,500 | €2,000 |
| ↳ Rent, fixed | €900 | €900 |
| Wants, 30% | €900 | €1,200 |
| ↳ Travel, fixed | €100 | €100 |
| Savings, 20% | €600 | €800 |
| ↳ Investments, 75% of Savings | €450 | €600 |
| ↳ Emergency fund, 25% of Savings | €150 | €200 |

**Advanced test.** A €2,000 bonus defaults to unallocated. An enabled bonus-only rule sends €1,600 to Investments and €400 to Travel. The salary plan stays unchanged. Show bonus funding as a separate addition to the corresponding parent and child totals. If a broad rule also matches the bonus, preview the conflict and apply the chosen priority once.

## 5. Recurrence and history — P1

A plan repeats monthly until changed. Use Sure’s configured budget period boundaries, including custom month starts. Show the actual date range before saving. Keep each personal or household plan independent.

| ID | Requirement |
|---|---|
| R1 | Save a recurring plan with a start period. Apply it even if the user skips opening the app for several months. Opening or refreshing the same period twice cannot duplicate allocations. |
| R2 | Every change offers “This month only”, “This and following months” and “Selected range”. Preview the affected periods, amounts, later scheduled changes, manual exceptions and rollover consequences. |
| R3 | Version amounts, hierarchy, income filters, calculation methods, percentages, rule priority and carry settings together. Preserve existing monthly budgets as historical records. Never apply the latest template retrospectively by default. |
| R4 | Proposed precedence is a month-specific override, then a bounded exception, then the active recurring version. A later scheduled version takes effect on its own date. Require an explicit choice before replacing overlapping edits. An exception ends by resuming the version applicable at that date. |
| R5 | Distinguish correcting actual transactions from revising the plan. A January expense correction updates actuals and dependent carry through June. It does not rewrite February’s scheduled rules. Preserve closed-period planned amounts unless the user explicitly requests a recalculation. Show any resulting variance. |
| R6 | Record who changed what, when, the effective period and prior values. Preview before applying, save related edits together and reject conflicting stale edits with a reload option. |

**Timeline test.** December and January Needs are €1,000. A change effective February sets €1,200. March alone is €1,350. April resumes €1,200. Editing January alone to €950 leaves every other planned amount intact. A January carry change can still affect later available balances.

## 6. Travel funds and rollover — P0 reuse, P2 expansion

**Core rule.** Available this month = opening carry + new allocation + explicit adjustments − net spending. The next opening carry follows that category’s rollover policy. A shared child has no separate carry until given its own allocation. A parent includes reserved child balances once and cannot lend them to other children automatically.

| Month | Opening carry | New | Spent | Closing |
|---|---:|---:|---:|---:|
| January | €0 | €100 | €0 | €100 |
| February | €100 | €100 | €0 | €200 |
| March | €200 | €100 | €50 | €250 |
| April | €250 | €100 | €0 | €350 |
| May | €350 | €100 | €0 | €450 |
| June | €450 | €100 | €0 | **€550** |
| July | €550 | €100 | €400 | €250 |
| August | €250 | €100 | €0 | €350 |

If nothing was spent through June, the answer is €600. With the March purchase, June’s €600 Wants allocation plus €450 of reserved carry gives €1,050 available before spending. A €500 June trip leaves €50 for Travel and €550 for Wants in total. The cash-flow report records the full €500 in June.

| ID | Requirement |
|---|---|
| F1 | Make reset and surplus-only rollover discoverable per category. Show the opening balance, this month’s addition, spending and available balance on the budget row and detail page. Explain what happens to existing carry before disabling rollover. |
| F2 | P2 adds optional deficit carry and capped accumulation. A €30 deficit reduces next month’s €100 to €70 only in deficit mode. With €1,950 saved against a €2,000 cap, allocate €50 of a planned €100 and leave €50 in the parent pool. Do not discard existing money when reducing a cap. |
| F3 | Funds lists current balances, monthly additions, optional targets, progress and an estimated completion month where calculable. Open a fund for its history, linked spending and adjustments. Allow uncapped funds without deadlines. A progress target need not be a hard cap. |
| F4 | A fund is a virtual reservation. Creating one never moves cash or creates a synthetic expense. Link existing goals where appropriate. A goal and fund representing the same reservation must share one amount in cash totals. |
| F5 | Preserve independent carry chains across households and personal plans. Warn on currency changes, category removal, archiving or conversion to shared mode. Require a deliberate destination for existing reserves. |

## 7. Free to spend — P2

Start from accessible liquid balances. Deduct distinct backed reservations and unpaid commitments due before a clearly displayed cutoff. Show the calculation, account list, excluded balances, last sync and missing conversion data. Proposed default cutoff is the end of the current budget period. Keep projected income separate.

**Reconciliation test.** €5,000 cash less €550 Travel, €900 Laptop, €600 Car, €1,200 Gifts and €750 uncovered bills leaves **€1,000**. If €200 of bills is already reserved in those funds, deduct only €550 of additional bills and show €1,200 free. Once a bill clears, remove the pending obligation as the account balance falls. If reservations exceed cash, show a shortfall. If coverage is uncertain, label the estimate incomplete and explain why.

## 8. Interface and accessibility

| Surface | Required experience |
|---|---|
| Home | Reorder and hide existing widgets. Pin saved views. Show unallocated income and a compact budget summary. Optional free-to-spend card opens its calculation. |
| Views | Named list, search, prominent period selector, total, trend, breakdown and expandable transactions. Show active filters as removable chips. |
| Budget | Period navigation, income basis, assigned and unassigned totals, collapsible rows, inline amount or percentage editing, visible save scope and clear warnings. Keep collapsed totals readable. |
| Funds | Show available money first, then target progress and contributions. Distinguish planned additions from cash backing. |
| Phone and installed PWA | Proposed bottom navigation for Home, Transactions, Views, Plan and More. Use stacked rows and full-width editors. Preserve scroll position and filters on return. No horizontal page scrolling at 360 px. |
| All surfaces | Respect light/dark themes, locale, currency and time zone. Meet WCAG 2.2 AA as a design target. Provide keyboard focus, text equivalents for charts, labeled controls, touch targets around 44 px and status cues beyond color. |

Provide explicit first-use, no matches, missing data, loading, stale, offline and failed-save states. Do not show an unsaved change as confirmed. Retain the existing installation flow. Avoid caching sensitive reports for offline use without a separate privacy decision. Full offline editing is outside scope.

## Upstream map

Baseline [we-promise/sure, 25 December 2026](https://github.com/we-promise/sure/commit/591fbc3f8d0b65c6242a4ca725938f968f131ebc). Links below are pinned to this revision. Recheck before starting each phase.

| Ref | Reuse from upstream | Extend or build in the fork |
|---|---|---|
| U1 | [Reports](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/controllers/reports_controller.rb), [transaction search](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/models/transaction/search.rb), [period picker](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/components/UI/period_picker.rb). Reporting already has dates, account and category filters and multi-category trends. | V1–V7. Store named definitions and pins. Apply consistent multi-category semantics across every metric. Reuse the filter language for income, keeping income rules independent of later view edits. |
| U2 | [Dashboard preferences](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/models/user.rb#L878), [widget sizing](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/javascript/controllers/dashboard_widget_size_controller.js). Existing sections can be reordered, collapsed and hidden. | Dynamic cards for saved views, responsive summaries, private links and shared period behavior. |
| U3 | [Budget categories](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/models/budget_category.rb#L465), [budget totals](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/models/budget.rb#L526). Root totals already exclude children. Shared pools and assigned children exist. Parent synchronization can preserve an old reserve and raise the parent. | B1–B5. Fixed-ceiling mode, allocation previews, explicit zero, separate planned and spendable balances. Audit move, copy and edit paths together. |
| U4 | [Category validation](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/models/category.rb#L452) supports parent and child. | B6. Deeper trees need changes to validation, reports, imports, search, rollups and editors. Removing the depth check alone is insufficient. |
| U5 | [Income statement](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/models/income_statement.rb), [budget controller](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/controllers/budgets_controller.rb). Existing actuals, expected income and month copying. | I1–I7. Source eligibility, forecasts, ordered distribution rules, percentages, rounding and reconciliation. |
| U6 | [Monthly budget creation and ownership](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/models/budget.rb#L79). Periods, permissions and copying provide a base. | R1–R6. Effective dates, exceptions, snapshots, change history, forward previews and conflict handling. Copying a prior month alone cannot express future changes. |
| U7 | [Rollover calculator](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/models/budget/rollover_calculator.rb#L209) carries positive surplus and recomputes forward. | F1–F5. Expose history, cap contributions, handle deficits, preserve child balances and integrate with recurring plans. |
| U8 | [Goals](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/models/goal.rb), [cash and goal reservations](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/models/budget.rb#L258). | Link funds to goals, match outstanding bills, deduplicate commitments and explain shortfalls. |
| U9 | [Web manifest](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/views/pwa/manifest.json.erb), [service worker](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/views/pwa/service-worker.js). | Test installed navigation, phone layouts, privacy and stale states. Preserve existing web installation support. |
| U10 | [Investment flows](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/views/reports/_investment_flows.html.erb), [budget performance](https://github.com/we-promise/sure/blob/591fbc3f8d0b65c6242a4ca725938f968f131ebc/app/views/reports/_budget_performance.html.erb). | Verify transfer classification and historical comparisons against saved-view totals before adding new calculations. |

### Upstream work to check before implementation

These were open proposals during the review. Their inclusion in a release is unverified. Do not depend on them until reviewed and merged.

- [#6474](https://github.com/we-promise/sure/pull/6474) separates budget exclusions from reporting. Check how exclusions interact with income filters.
- [#6106](https://github.com/we-promise/sure/pull/6106) covers past budget performance. Compare historical reporting before duplicating it.
- [#4665](https://github.com/we-promise/sure/pull/4665) addresses independent rollover at zero allocation. Verify explicitly funded zero versus shared behavior.
- [#6029](https://github.com/we-promise/sure/pull/6029) and [#5218](https://github.com/we-promise/sure/pull/5218) address investment transfers. Agree on counting rules before adding a contribution measure.

## 9. Delivery and release checks

| Stage | Deliverable | Exit condition |
|---|---|---|
| Baseline | Verify deployed version, upstream changes, existing totals and responsive patterns. | Capture representative personal and household examples before changing behavior. |
| P0a | Saved views, reusable filters and dashboard pins. | Home and Investments reconcile to underlying entries on desktop and phone. Edits refresh both surfaces. |
| P0b | Parent ceilings, salary selection, mixed amounts and percentages, existing rollover controls. | Needs, overspending and salary examples pass. Legacy plans retain their original semantics until converted. |
| P1 | Recurrence, historical versions, exceptions, alternative income bases and multiple rules. | Scheduling February, overriding March, correcting January and allocating a bonus reconcile even across skipped months. |
| P2 | Funds, caps, deficit carry, cash reconciliation and optional deeper nesting. | Travel and free-cash examples pass. Release additional depth separately after verifying all reporting paths. |

**Upgrade and recovery.** Preserve original identifiers and history. Offer opt-in conversion with a before/after preview. Never reinterpret legacy zero amounts without confirmation. Validate on a restored copy and provide a tested recovery path. Maintain upstream attribution and AGPL notices and review source availability before distributing or hosting changes.

**Cross-cutting acceptance checks**

- Unauthorized users cannot read private views, infer balances from widgets or edit plans through direct links. Invalidate affected summaries when permissions change.
- A €100 split with €60 Home and €40 Travel shows €100 for both together. A €10 Home refund makes Home €50. A linked €500 contribution appears once without inflating spending.
- Verify month-end, leap day, time zones, missing months, reversals, renamed categories and missing rates. Refreshing never posts a transaction.
- Historical edits refresh dependent results without double carry. Concurrent or failed edits never leave half a plan saved.
- Test keyboard access, screen-reader summaries, dark mode and narrow screens in browser and installed modes. Proposed performance target is a usable saved view in two seconds at the 95th percentile on a representative 50,000-entry household after warm-up. Establish device and server baselines before making this a release gate.
- Validate with synthetic data. Keep financial details out of analytics. Measure success by reconciled totals, time to reopen a saved view and ability to complete planning without external calculations.

## 10. Decisions still open

| Question | Proposed default |
|---|---|
| How should multiple paychecks work? | Replace each matched expected payment individually. Require review for ambiguous matches. |
| What counts toward savings? | Count designated contributions once. Keep transfers out of expenses. Show withdrawals separately. |
| Can fixed amounts and multiple rules fund one row? | Use one base allocation with separately labeled additional funding. |
| Should views be shared? | Private first. Add explicit household sharing later if requested. |
| How should corrected income affect closed periods? | Update actuals immediately. Preview a separate recalculation before revising historical planned amounts. |
| How deep should nesting go? | Ship two levels initially. Evaluate a third level before allowing arbitrary depth. |

