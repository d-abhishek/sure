class SavedView
  include ActiveModel::Model
  include ActiveModel::Attributes

  def to_param
    id
  end

  PERIODS = %w[30 90 year trailing_year all custom].freeze
  attribute :id, :string
  attribute :name, :string
  attribute :period, :string, default: "90"
  attribute :start_date, :date
  attribute :end_date, :date
  attribute :pinned, :boolean, default: false
  attribute :descendants, :boolean, default: true
  MEASURES = %w[expenses net income contributions].freeze
  attribute :measure, :string, default: "expenses"
  validates :measure, inclusion: { in: MEASURES }

  def amount(totals)
    case measure
    when "income" then totals.income_money
    when "contributions"
      totals.transfer_outflow_money + totals.expense_money + totals.transfer_inflow_money + totals.income_money
    when "net" then totals.expense_money - totals.income_money
    else totals.expense_money
    end
  end

  attribute :search, :string
  %i[category_ids excluded_categories account_ids tag_ids types].each do |key|
    attribute key, default: -> { [] }
  end

  validates :name, presence: true, length: { maximum: 64 }
  validates :period, inclusion: { in: PERIODS }
  validates :search, length: { maximum: 120 }
  validate do
    errors.add(:period, :invalid) if period == "custom" && !(start_date && end_date && start_date <= end_date)
    errors.add(:types, :invalid) unless (types - %w[expense income transfer]).empty?
  end

  def self.for_user(user)
    user.preferences.to_h.fetch("saved_views", []).map { |row| new(row) }
  end

  def persisted?
    id.present?
  end

  def save_for(user)
    return false unless valid? && accessible?(user)

    user.with_locked_preferences do |prefs|
      rows = prefs["saved_views"] ||= []
      if persisted?
        row = rows.find { |item| item["id"] == id } or raise ActiveRecord::RecordNotFound
        row.replace(attributes.as_json)
      else
        self.id = SecureRandom.uuid
        rows << attributes.as_json
      end
    end
    true
  end

  def move_for(user, direction)
    return unless %w[up down].include?(direction)

    user.with_locked_preferences do |prefs|
      rows = prefs.fetch("saved_views", [])
      index = rows.index { |row| row["id"] == id }
      raise ActiveRecord::RecordNotFound unless index

      target = direction == "up" ? index - 1 : index + 1
      rows.insert(target, rows.delete_at(index)) if target.between?(0, rows.length - 1)
    end
  end

  def destroy_for(user)
    user.with_locked_preferences do |prefs|
      prefs.fetch("saved_views", []).delete_if { |row| row["id"] == id }
    end
  end

  def accessible?(user)
    { category_ids: user.family.categories, excluded_categories: user.family.categories, account_ids: user.accessible_accounts, tag_ids: user.family.tags }.each do |key, scope|
      ids = public_send(key)
      errors.add(key, :invalid) if ids.any? && (ids - scope.where(id: ids).pluck(:id).map(&:to_s)).any?
    end
    errors.empty?
  end

  def budget_comparison(user, search)
    return unless category_ids.one? && descendants && excluded_categories.empty? && account_ids.empty? &&
      tag_ids.empty? && self.search.blank? && types.empty? && measure.in?(%w[net expenses]) && search.start_date

    first = Date.iso8601(search.start_date)
    last = Date.iso8601(search.end_date)
    owner = user.family.personal_budgets? ? user.id : nil
    budgets = user.family.budgets.where(user_id: owner, start_date: first..last, currency: user.family.currency)
      .where.not(budgeted_spending: nil).includes(budget_categories: :category).order(:start_date)
    cursor = first
    planned = 0.to_d
    opening = 0.to_d
    budgets.each do |month|
      return unless month.start_date == cursor && month.end_date <= last
      line = month.budget_categories.find { |row| row.category_id == category_ids.first }
      return if !line || line.inherits_parent_budget?

      planned += line.budgeted_spending
      opening = line.display_rolled_over_amount if cursor == first
      cursor = month.end_date + 1
    end
    [ planned, opening ] if cursor == last + 1 && planned.positive?
  end

  def filters(family)
    today = family.local_date
    first = case period
    when "30", "90" then today - period.to_i + 1
    when "year" then today.beginning_of_year
    when "trailing_year" then today.prev_year + 1
    when "custom" then start_date
    end
    ids = category_ids
    if descendants && ids.any?
      ids |= family.categories.where(parent_id: ids).pluck(:id)
    end
    omitted = excluded_categories
    if descendants && omitted.any?
      omitted |= family.categories.where(parent_id: omitted).pluck(:id)
    end
    { excluded_categories: omitted.presence, category_ids: ids.presence, account_ids: account_ids.presence, tag_ids: tag_ids.presence,
      search: search.presence, types: measure == "contributions" ? nil : types.presence,
      contributions_only: measure == "contributions" ? true : nil, start_date: first&.iso8601,
      end_date: (period == "custom" ? end_date : today).iso8601 }.compact
  end
end
