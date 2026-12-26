class Budget::AllocationPlan
  include ActiveModel::Model

  attr_reader :percentage_base, :budget, :rules, :groups, :amounts, :base, :unassigned

  def initialize(budget, rules = nil, revision: nil)
    @submitted_revision = revision
    super()
    @budget = budget
    @original = budget.allocation_rules
    @groups = BudgetCategory::Group.for(budget.budget_categories.to_a.select(&:category_id))
    @groups.sort_by! { |group| group.budget_category.budgeted_spending.to_d.positive? ? [ 0, group.name ] : [ 1, group.name ] }
    @rules = rules || budget.allocation_rules.presence || defaults
    @amounts = {}
    @unassigned = {}
  end

  def defaults
    return @defaults if @defaults

    lines = budget.budget_categories.index_by(&:category_id).transform_values do |row|
      { "unit" => row.inherits_parent_budget? ? "shared" : "fixed",
        "value" => row.budgeted_spending.to_d.to_s("F"), "carry" => row.rollover_enabled? ? "1" : "0" }
    end
    # Legacy budgets can store child amounts outside the parent. Convert only
    # the proposed plan, preserving the larger of the ceiling and reservations.
    minimum = groups.sum do |group|
      parent = lines.fetch(group.category.id)
      children = group.budget_subcategories.sum { |child| child.budgeted_spending.to_d }
      amount = [ parent["value"].to_d, children ].max
      parent["value"] = amount.to_s("F")
      amount
    end
    initial = [ budget.expected_income.to_d, budget.budgeted_spending.to_d, minimum ].max
    @defaults = { "basis" => "fixed", "fixed" => initial.to_s("F"),
      "sources" => [], "lines" => lines, "scope" => "once" }
  end

  def line(row)
    rules.fetch("lines", {})[row.category_id] || defaults["lines"][row.category_id]
  end

  def precision
    @precision ||= [ Money.new(0, budget.currency).currency.default_precision, 4 ].min
  end

  def income
    @income ||= if filtered?
      budget.filtered_income(account_ids: rules["accounts"], tag_ids: rules["tags"], description: rules["description"])
    else
      budget.income_breakdown
    end
  end

  def filtered?
    rules["basis"].in?(%w[selected except expected]) && rules.values_at("accounts", "tags", "description").any?(&:present?)
  end

  def accounts
    @accounts ||= budget.current_user.accessible_accounts.where(id: budget.reporting_account_ids).order(:name)
  end

  def revision
    @submitted_revision || (budget.persisted? ? budget.updated_at.iso8601(6) : "new")
  end

  def calculate
    errors.clear
    @amounts.clear
    @unassigned.clear
    return invalid(:currency) if budget.currency != budget.family.currency
    return invalid(:invalid) unless %w[once repeat range].include?(rules["scope"])
    return invalid(:range) if rules["scope"] == "range" && !range_ends.include?(rules["through"])
    return invalid(:invalid) unless rules["lines"].is_a?(Hash)
    ids = budget.budget_categories.map(&:category_id)
    return invalid(:missing) if (rules["lines"].keys - ids).any?
    return invalid(:invalid) unless rules["lines"].values.all? { |rule| rule.is_a?(Hash) }
    return invalid(:invalid) if rules["lines"].values.any? { |r| %w[cap target].any? { |key| r[key].present? && !number(r[key]) } }
    links = rules["lines"].values.filter_map { |r| r["goal"].presence }
    return invalid(:goal) if links.any? && (links.uniq.size != links.size || (links - budget.family.goals.ids).any?)

    @base = case rules["basis"]
    when "fixed" then number(rules["fixed"])
    when "all" then income.total
    when "previous", "avg3", "avg6", "avg12"
      periods = rules["basis"] == "previous" ? 1 : rules["basis"].delete_prefix("avg").to_i
      history = (1..periods).sum do |offset|
        first, last = Budget.period_for(budget.start_date.prev_month(offset), family: budget.family)
        budget.income_breakdown(Period.custom(start_date: first, end_date: last)).total
      end
      history.to_d / periods
    when "selected", "except", "expected"
      return invalid(:sources) if (Array(rules["accounts"]) - accounts.reorder(nil).ids).any?
      return invalid(:sources) if (Array(rules["tags"]) - budget.family.tags.ids).any?
      selected = Array(rules["sources"]).compact_blank.uniq
      return invalid(:sources) if selected.empty? || (selected - ids).any?
      received = income.category_totals.sum do |item|
        category = item.category
        selected.include?(category.id) && !selected.include?(category.parent_id) ? item.total : 0
      end
      case rules["basis"]
      when "except" then income.total - received
      when "expected" then received.positive? ? received : number(rules["fixed"])
      else received
      end
    end
    return invalid(:invalid) unless base && base >= 0
    @base = base.to_d.round(precision)
    @percentage_base = base
    distribute(groups.map(&:budget_category), base)
    groups.each do |group|
      parent = group.budget_category
      distribute(group.budget_subcategories, amounts.fetch(parent.category_id, 0), parent)
    end
    apply_extra_income if errors.empty? && rules["basis"] == "selected"
    errors.empty?
  end

  Change = Data.define(:name, :before, :after, :shared_before, :shared_after)

  # Compare against the selected month's stored allocations. Apply caps in
  # child-first order, keeping the scheduled rules intact for future months.
  def proposed_amounts
    return amounts if errors.any? || amounts.empty?

    proposed = amounts.dup
    groups.each do |group|
      parent = group.budget_category
      children = group.budget_subcategories
      children.each { |child| apply_preview_cap(child, proposed, 0) }
      apply_preview_cap(parent, proposed, children.sum { |child| proposed.fetch(child.category_id) })
    end
    proposed
  end

  def allocation_changes
    proposed = proposed_amounts
    groups.flat_map do |group|
      [ group.budget_category, *group.budget_subcategories ].filter_map do |row|
        before = row.budgeted_spending.to_d
        after = proposed.fetch(row.category_id)
        shared_before = row.inherits_parent_budget?
        shared_after = line(row)["unit"] == "shared"
        next if before == after && shared_before == shared_after

        Change.new(row.category.display_name_with_parent, before, after, shared_before, shared_after)
      end
    end
  end

  Preview = Data.define(:month, :status, :amount, :message)

  def schedule
    return [] if rules["scope"] == "once" || errors.any?

    through = rules["scope"] == "range" ? range_ends.fetch(rules["through"]) : range_ends.values.last || budget.start_date
    return [] unless through

    existing = budget.family.budgets.where(user_id: budget.user_id, start_date: budget.start_date..through)
      .index_by(&:start_date)
    rows = [ Preview.new(budget.name, :proposed, base, nil) ]
    range_ends.values.take_while { |date| date <= through }.each do |date|
      month = existing[date]
      if month&.initialized? && !month.allocation_rules&.dig("inherited")
        recurring = month.allocation_rules&.dig("scope") == "repeat" || month.allocation_rules&.dig("continuation")
        state = if rules["scope"] == "range"
          :blocked
        elsif recurring
          :superseded
        else
          :preserved
        end
        rows << Preview.new(month.name, state, month.expected_income, nil)
        break if state == :superseded
      elsif month&.initialized? && month.end_date < budget.family.local_date && rules["scope"] == "repeat"
        rows << Preview.new(month.name, :preserved, month.expected_income, nil)
      else
        rows << preview_period(date)
      end
    end
    rows
  end

  def start_options
    current, = Budget.period_for(budget.family.local_date, family: budget.family)
    choices = (-24..24).map { |offset| current.next_month(offset) }
    choices << budget.start_date
    choices.uniq.sort.select { |date| valid_window.cover?(date) }
      .map { |date| [ I18n.l(date, format: :month_year), date.strftime("%Y-%m") ] }
  end

  def range_ends
    @range_ends ||= (1..23).map { |i| budget.start_date.next_month(i) }
      .take_while { |date| valid_window.cover?(date) }
      .index_by { |date| date.strftime("%Y-%m") }
  end

  def releases
    budget.budget_categories.filter_map do |row|
      next if row.rolled_over_amount.zero?
      next if line(row)["carry"] == "1" && line(row)["unit"] != "shared"

      amount = Money.new(row.rolled_over_amount, budget.currency).format
      key = [ budget.id, row.category_id, row.rolled_over_amount.to_s ].join("/")
      [ key, I18n.t("allocation_plans.release", name: row.name, amount:, month: budget.name) ]
    end.to_h
  end

  def pending_releases
    @pending_releases || releases
  end

  def save(automatic: false, confirmed: [])
    return save_draft(confirmed) if budget.new_record?
    return save_range(confirmed) if rules["scope"] == "range"

    budget.with_lock do
      return invalid(:stale) if budget.allocation_rules != @original || revision != budget.updated_at.iso8601(6)
      budget.budget_categories.reset
      @groups = BudgetCategory::Group.for(budget.budget_categories.to_a.select(&:category_id))
      return false unless calculate

      unless automatic
        @pending_releases = releases
        return invalid(:release) if (@pending_releases.keys - confirmed).any?
      end

      stored = rules.except("scheduled").merge("author" => budget.current_user.id)
      if rules["lines"].values.any? { |line| line["cap"].present? }
        stored["scheduled"] = amounts.transform_values { |value| value.to_d.to_s("F") }
      end
      if !automatic && rules["scope"] == "once" && @original
        template = @original["continuation"]
        template ||= @original if @original["scope"] == "repeat" && !@original["inherited"]
        stored["continuation"] = template if template
      end
      unless automatic
        Budget::Revision.create!(budget:, user: budget.current_user, previous: @original.presence || defaults, proposed: stored)
      end
      budget.update!(allocation_rules: stored,
        budgeted_spending: base, expected_income: base)
      budget.budget_categories.each do |row|
        next unless row.category_id
        row.update!(budgeted_spending: amounts.fetch(row.category_id),
          rollover_enabled: line(row)["carry"] == "1" && line(row)["unit"] != "shared")
      end
    end
    true
  end

  # Resolve only explicit templates. Derived months must never shadow their source.
  def self.refresh(budget)
    user = budget.current_user
    return unless user && budget.editable_by?(user)

    rules = budget.allocation_rules
    if rules.blank? || rules["inherited"]
      source = budget.family.budgets.where(user_id: budget.user_id)
        .where("start_date < ? AND (allocation_rules ->> 'scope' = 'repeat' OR allocation_rules -> 'continuation' IS NOT NULL)", budget.start_date)
        .where("allocation_rules -> 'inherited' IS NULL")
        .order(start_date: :desc).first
      return unless source

      template = source.allocation_rules
      template = template.fetch("continuation", template)
      return unless template["author"] == user.id

      # Fill unopened months so a recurring Travel fund earns each contribution.
      date = source.start_date.next_month
      while date < budget.start_date
        start_date, end_date = Budget.period_for(date, family: budget.family)
        month = budget.family.budgets.find_or_create_by!(user_id: budget.user_id, start_date:, end_date:) do |record|
          record.currency = source.currency
        end
        if !month.initialized? || month.allocation_rules&.fetch("inherited", false)
          month.current_user = user
          month.sync_budget_categories
          apply_template(month, template)
        end
        date = date.next_month
      end
      apply_template(budget, template)
    elsif budget.current? && rules["author"] == user.id
      apply_template(budget, rules, inherited: false)
    end
  end

  # A later manual month can prevent the usual lazy refresh. Fill gaps
  # immediately when backdating, stopping before a newer standing plan.
  def fill_history
    return unless rules["scope"] == "repeat" && budget.end_date < budget.family.local_date

    date = budget.start_date.next_month
    while date <= budget.family.local_date
      first, last = Budget.period_for(date, family: budget.family)
      month = budget.family.budgets.find_or_create_by!(user_id: budget.user_id, start_date: first, end_date: last) do |row|
        row.currency = budget.currency
      end
      existing = month.allocation_rules
      break if existing.present? && !existing["inherited"] && (existing["scope"] == "repeat" || existing["continuation"])

      unless month.initialized?
        month.current_user = budget.current_user
        month.sync_budget_categories
        self.class.apply_template(month, rules.merge("author" => budget.current_user.id))
        if month.errors.any?
          errors.add(:base, [ month.name, month.errors.full_messages.to_sentence ].join(" · "))
          raise ActiveRecord::Rollback
        end
      end
      date = date.next_month
    end
  end

  def self.apply_template(budget, template, inherited: true)
    return if budget.initialized? && budget.end_date < budget.family.local_date
    template = template.except("scheduled")
    rules = inherited ? template.merge("inherited" => true) : template
    plan = new(budget, rules)
    unless plan.calculate
      budget.errors.add(:base, plan.errors.full_messages.to_sentence)
      return
    end
    scheduled = budget.allocation_rules&.fetch("scheduled", {}) || {}
    return if budget.allocation_rules&.except("scheduled") == rules && budget.expected_income == plan.base &&
      budget.budget_categories.all? { |row| scheduled.fetch(row.category_id, row.budgeted_spending).to_d == plan.amounts[row.category_id] }

    plan.save(automatic: true)
  end

  private
    def apply_preview_cap(row, proposed, protected_amount)
      rule = line(row)
      return unless rule["carry"] == "1" && rule["cap"].present? && rule["unit"] != "shared"

      proposed[row.category_id] = Budget::RolloverCalculator.capped_allocation(
        scheduled: proposed.fetch(row.category_id), opening: row.rolled_over_amount, cap: rule["cap"], protected_amount:
      )
    end

    def valid_window
      @valid_window ||= Budget.planning_window(budget.family)
    end

    # Build an unsaved month so previewing a range cannot create budget
    # history or advance a fund's carry chain.
    def preview_period(date)
      first, last = Budget.period_for(date, family: budget.family)
      month = budget.dup
      month.assign_attributes(start_date: first, end_date: last, current_user: budget.current_user)
      budget.budget_categories.each do |line|
        copy = line.dup
        copy.category = line.category
        month.budget_categories << copy
      end
      plan = self.class.new(month, rules.merge("scope" => "once"))
      if plan.calculate
        Preview.new(month.name, :proposed, plan.base, nil)
      else
        Preview.new(month.name, :review, nil, plan.errors.full_messages.to_sentence)
      end
    end

    def save_draft(confirmed)
      return invalid(:stale) unless revision == "new"

      Budget.transaction do
        month = budget.family.budgets.find_or_create_by!(user_id: budget.user_id,
          start_date: budget.start_date, end_date: budget.end_date) { |row| row.currency = budget.currency }
        month.lock!
        if month.initialized?
          invalid(:stale)
          raise ActiveRecord::Rollback
        end
        month.current_user = budget.current_user
        month.sync_budget_categories
        plan = self.class.new(month, rules)
        unless plan.save(confirmed:)
          @pending_releases = plan.pending_releases
          errors.merge!(plan.errors)
          raise ActiveRecord::Rollback
        end
        true
      end
    end

    def save_range(confirmed)
      return false unless calculate

      @pending_releases = {}
      snapshot = rules.except("through").merge("scope" => "once")
      Budget.transaction do
        date = budget.start_date
        while date <= range_ends.fetch(rules["through"])
          first, last = Budget.period_for(date, family: budget.family)
          month = budget.family.budgets.find_or_create_by!(user_id: budget.user_id, start_date: first, end_date: last) do |row|
            row.currency = budget.currency
          end
          month.lock!
          if date == budget.start_date && revision != month.updated_at.iso8601(6)
            invalid(:stale)
            raise ActiveRecord::Rollback
          end
          if date != budget.start_date && month.initialized? && !month.allocation_rules&.dig("inherited")
            invalid(:conflict, month: month.name)
            raise ActiveRecord::Rollback
          end
          month.current_user = budget.current_user
          month.sync_budget_categories
          plan = self.class.new(month, snapshot)
          @pending_releases.merge!(plan.releases)
          unless plan.save(confirmed:)
            errors.add(:base, [ month.name, plan.errors.full_messages.to_sentence ].join(" · "))
            raise ActiveRecord::Rollback
          end
          date = date.next_month
        end
        true
      end
    end

    # Each source is disjoint from the primary pool. Top-ups are added after
    # percentage allocation so a bonus cannot inflate salary-based targets.
    def apply_extra_income
      extras = rules.fetch("extras", []).reject { |item| item.values.all?(&:blank?) }
      return if extras.empty?

      categories = budget.budget_categories.index_by(&:category_id)
      totals = income.category_totals.index_by { |item| item.category.id }
      sources = rules["sources"] + extras.pluck("source")
      return invalid(:sources) if sources.any? { |id| sources.include?(categories[id]&.category&.parent_id) }

      added = 0.to_d
      extras.group_by { |item| item["source"] }.each do |id, splits|
        return invalid(:sources) unless categories[id] && totals[id] && !rules["sources"].include?(id)
        available = totals[id].total.to_d.round(precision)
        used = 0.to_d
        percent = 0.to_d
        splits.each do |split|
          target = categories[split["target"]]
          share = number(split["percent"])
          return invalid(:invalid) unless target && share && line(target)["unit"] != "shared"
          percent += share
          return invalid(:percent, name: categories[id].name) if percent > 100

          cumulative = (available * percent / 100).round(precision)
          extra = cumulative - used
          used = cumulative
          amounts[target.category_id] += extra
          if target.subcategory?
            amounts[target.category.parent_id] += extra
          else
            unassigned[target.category_id] += extra
          end
        end
        added += used
      end
      @base += added
    end

    def number(value)
      return unless /\A\d{1,14}(?:\.\d{1,4})?\z/.match?(value.to_s)

      value.to_d
    end

    def invalid(key, **args)
      errors.add(:base, I18n.t("allocation_plans.errors.#{key}", **args))
      false
    end

    def distribute(rows, pool, parent = nil)
      percentages = {}
      rows.each do |row|
        rule = line(row)
        value = number(rule["value"])
        case rule["unit"]
        when "shared"
          return invalid(:invalid) unless parent
          amounts[row.category_id] = 0
        when "fixed"
          return invalid(:invalid) unless value
          amounts[row.category_id] = value.round(precision)
        when "percent"
          return invalid(:invalid) unless value && value <= 100
          percentages[row.category_id] = value
        else
          return invalid(:invalid)
        end
      end

      label = parent&.name || I18n.t("allocation_plans.income")
      return invalid(:percent, name: label) if percentages.values.sum > 100

      # Round the group once, then award spare minor units by largest remainder.
      raw = percentages.transform_values { |pct| pool * pct / 100 }
      rounded = raw.transform_values { |amount| amount.floor(precision) }
      unit = BigDecimal("1") / (10**precision)
      count = ((raw.values.sum.to_d.round(precision) - rounded.values.sum) / unit).to_i
      raw.keys.sort_by { |id| [ rounded[id] - raw[id], id ] }.first(count).each { |id| rounded[id] += unit }
      amounts.merge!(rounded)

      left = pool - rows.sum { |row| amounts.fetch(row.category_id) }
      unassigned[parent&.category_id] = left
      invalid(:excess, name: label, amount: Money.new(-left, budget.currency).format) if left.negative?
    end
end
