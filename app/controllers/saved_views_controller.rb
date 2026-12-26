class SavedViewsController < ApplicationController
  before_action :load_view, only: %i[show edit update destroy summary move]

  def index
    @views = SavedView.for_user(Current.user)
  end

  def new
    @view = SavedView.new
    if params[:copy].present?
      original = find_view(params[:copy])
      @view.assign_attributes(original.attributes.except("id", "pinned"))
      @view.accessible?(Current.user)
    end
    set_choices
  end

  def show
    @periods = @view.period == "custom" ? SavedView::PERIODS : SavedView::PERIODS - [ "custom" ]
    if params[:period].in?(SavedView::PERIODS - [ "custom" ])
      @view.period = params[:period]
    end
    return unless @view.accessible?(Current.user)

    search = search_for_view
    @totals = search.totals
    data = search.monthly_breakdown(@view.measure)
    months = Hash.new(0)
    categories = Hash.new(0)
    data.each do |(date, id), amount|
      months[date.to_date] += amount
      categories[id] += amount
    end
    @comparison = @view.budget_comparison(Current.user, search)
    first = search.start_date ? Date.iso8601(search.start_date) : months.keys.min
    last = [ Date.iso8601(search.end_date), Current.family.local_date ].min
    if first && first <= last && first.next_year(100) > last
      date = first.beginning_of_month
      while date <= last
        months[date] = 0 unless months.key?(date)
        date = date.next_month
      end
      complete = months.select { |date, _| date >= first && date.end_of_month <= last }
      @average = complete.values.sum.to_d / complete.size if complete.any?
    end
    @analysis = { month: months.sort.reverse.to_h, category: categories.sort_by { |_, value| -value }.to_h }
    @labels = Current.family.categories.where(id: categories.keys).index_by(&:id).transform_values(&:display_name_with_parent)
    @previous = previous_amount(search) if search.start_date
    rows = search.transactions_scope
    if params[:month].present?
      month = months.keys.find { |date| date.iso8601 == params[:month] } or raise ActiveRecord::RecordNotFound
      rows = rows.where(entries: { date: month..month.end_of_month })
      @selection = I18n.l(month, format: :month_year)
    elsif params[:category].present?
      id = params[:category] == "none" ? nil : params[:category]
      raise ActiveRecord::RecordNotFound unless categories.key?(id)
      rows = rows.where(category_id: id)
      @selection = @labels[id] || I18n.t("saved_views.unassigned")
    end
    @pagy, @transactions = pagy(rows.merge(Entry.reverse_chronological).includes(:category, entry: :account), limit: safe_per_page(Current.user.transactions_per_page || 20))
  end

  def summary
    @totals = search_for_view.totals if @view.accessible?(Current.user)
    render layout: false
  end

  def edit
    @view.accessible?(Current.user)
    set_choices
  end

  def create
    @view = SavedView.new
    persist(:new)
  end

  def update
    persist(:edit)
  end

  def move
    @view.move_for(Current.user, params[:direction])
    redirect_to saved_views_path, status: :see_other
  end

  def destroy
    @view.destroy_for(Current.user)
    redirect_to saved_views_path, status: :see_other
  end

  private
    def set_choices
      categories = Current.family.categories.map { |c| [ c.id, c.display_name_with_parent ] }.sort_by(&:last)
      @choices = {
        category_ids: categories, excluded_categories: categories,
        account_ids: Current.user.accessible_accounts.order(:name).pluck(:id, :name),
        tag_ids: Current.family.tags.order(:name).pluck(:id, :name),
        types: %w[expense income transfer].map { |type| [ type, I18n.t("saved_views.#{type}") ] }
      }
    end

    def previous_amount(search)
      first = Date.iso8601(search.start_date)
      days = (Date.iso8601(search.end_date) - first).to_i + 1
      filters = @view.filters(Current.family).merge(start_date: (first - days).iso8601, end_date: (first - 1).iso8601)
      prior = Transaction::Search.new(Current.family, filters:, accessible_account_ids: search.accessible_account_ids)
      @view.amount(prior.totals)
    end

    def search_for_view
      Transaction::Search.new(Current.family, filters: @view.filters(Current.family),
        accessible_account_ids: Current.user.accessible_accounts.pluck(:id))
    end

    def load_view
      @view = find_view(params[:id])
    end

    def find_view(id)
      SavedView.for_user(Current.user).find { |view| view.id == id } || raise(ActiveRecord::RecordNotFound)
    end

    def persist(template)
      values = params.require(:saved_view).permit(:name, :period, :start_date, :end_date,
        :measure, :descendants, :pinned, :search, category_ids: [], excluded_categories: [], account_ids: [], tag_ids: [], types: [])
      values.each { |key, value| values[key] = value.compact_blank.uniq if value.is_a?(Array) }
      @view.assign_attributes(values)
      if params[:preview]
        if @view.valid? && @view.accessible?(Current.user)
          @preview = search_for_view.totals
        end
        set_choices
        render template
      elsif @view.save_for(Current.user)
        redirect_to saved_view_path(@view), status: :see_other
      else
        set_choices
        render template, status: :unprocessable_entity
      end
    end
end
