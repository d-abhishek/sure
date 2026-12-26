class Budget::Reservations
  Fund = Data.define(:line, :opening, :contribution, :spent) do
    def self.for(line)
      independent = line.subcategories.reject(&:inherits_parent_budget?)
      contribution = line.budgeted_spending.to_d - independent.sum { |child| child.budgeted_spending.to_d }
      spent = line.actual_spending - independent.sum(&:actual_spending)
      new(line, line.rolled_over_amount, contribution, spent)
    end

    def rule
      line.budget.allocation_rules.dig("lines", line.category_id) || {}
    end

    def target
      rule["target"].to_d
    end

    def completion
      return unless target > available && contribution.positive?
      return if rule["cap"].present? && target > rule["cap"].to_d

      line.budget.start_date.next_month(((target - available) / contribution).ceil)
    end

    def available
      opening + contribution - spent
    end
  end

  attr_reader :funds, :bills, :cash, :goals, :missing

  def initialize(budget, include_goals:)
    @budget = budget
    @funds = {}
    @coverage = {}
    budget.budget_categories.each do |line|
      next unless line.rollover_enabled? && !line.inherits_parent_budget?

      funds[line.category_id] = Fund.for(line)
      line.subcategories.select(&:inherits_parent_budget?).each { |child| @coverage[child.category_id] = line.category_id }
    end
    return unless budget.current? && budget.user_id.nil?

    @cash = budget.available_cash
    @goals = include_goals ? unique_goal_backing : 0
    @missing = budget.missing_cash_currencies.any?
    @bills = Hash.new(0)
    budget.open_bill_occurrences_by_category_id.each do |id, occurrences|
      occurrences.each do |item|
        bills[@coverage.fetch(id, id)] += item.remaining_spending_money.exchange_to(budget.currency).amount
      rescue Money::ConversionError
        @missing = true
      end
    end
  end

  def self.history(budget, category_id)
    budget.family.budgets.where(user_id: budget.user_id, currency: budget.currency)
      .where(start_date: budget.start_date.prev_month(11)..budget.start_date)
      .where.not(budgeted_spending: nil).order(start_date: :desc).includes(budget_categories: :category)
      .filter_map do |month|
        month.current_user = budget.current_user
        line = month.budget_categories.find { |row| row.category_id == category_id }
        Fund.for(line) if line&.rollover_enabled? && !line.inherits_parent_budget?
      end
  end

  def unique_goal_backing
    linked = funds.values.index_by { |fund| fund.rule["goal"] }
    return @budget.earmarked_for_goals if linked.keys.compact_blank.empty?

    ids = @budget.cash_accounts.map(&:id)
    scope = @budget.family.goals.where.not(state: Goal::RELEASED_STATES)
    Goal.prepared_for(@budget.family, scope:).sum do |goal|
      backing = goal.backing_within(ids, currency: @budget.currency)
      covered = [ linked[goal.id]&.available.to_d, 0 ].max
      [ backing - covered, 0 ].max
    end
  end

  def reserved
    funds.transform_values { |fund| [ fund.available, 0 ].max }
  end

  def uncovered
    self.class.uncovered(bills, reserved)
  end

  def self.uncovered(bills, reserved)
    bills.sum { |id, amount| [ amount - reserved.fetch(id, 0), 0 ].max }
  end

  def remaining
    cash - goals - reserved.values.sum - uncovered
  end

  def last_syncs
    @last_syncs ||= Sync.where(syncable: @budget.cash_accounts).group(:syncable_id).maximum(:completed_at)
  end
end
