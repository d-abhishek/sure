module AllocationPlansHelper
  # The initial render and live updates use the same currency and rounding.
  def allocation_totals(plan)
    money = ->(value) { value && format_money(Money.new(value, plan.budget.currency)) }
    proposed = plan.proposed_amounts
    remaining = plan.unassigned[nil]
    totals = { "income" => money.call(plan.base) }
    if plan.base && plan.rules["basis"] == "selected"
      totals["outside"] = money.call(plan.budget.actual_income - plan.base)
    end

    plan.groups.each do |group|
      id = group.category.id
      remaining += plan.amounts[id] - proposed[id] if remaining && proposed[id]
      balance = plan.unassigned[id]
      if balance && proposed[id]
        balance = proposed[id] - group.budget_subcategories.sum { |child| proposed.fetch(child.category_id, 0) }
      end
      left = money.call(balance)
      totals["left-#{id}"] = "#{t("allocation_plans.remaining")} #{left || "—"}"
      [ group.budget_category, *group.budget_subcategories ].each do |row|
        unit = plan.line(row)["unit"]
        next if unit == "shared"

        totals["amount-#{row.category_id}"] = money.call(proposed[row.category_id])
        next unless unit == "percent"

        base = row.subcategory? ? plan.amounts[id] : plan.percentage_base
        totals["base-#{row.category_id}"] = t("allocation_plans.denominator", amount: money.call(base)) if base
      end
    end
    totals["remaining"] = money.call(remaining)
    totals
  end
end
