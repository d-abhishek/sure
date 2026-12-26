class AllocationPlansController < ApplicationController
  include BudgetOwnership

  before_action :set_budget
  before_action :ensure_budget_editable!

  def edit
    @plan = Budget::AllocationPlan.new(@budget)
    @plan.calculate
  end

  def update
    input = params.require(:plan)
    rules = input.except(:lines).permit(:basis, :fixed, :scope, :through, :description, accounts: [], tags: [], sources: [], extras: %i[source target percent]).to_h
    lines = input.fetch(:lines, ActionController::Parameters.new)
    rules["lines"] = lines.keys.index_with do |id|
      lines[id].permit(:unit, :value, :carry, :deficit, :cap, :target, :goal).to_h
    end
    @source = @budget
    shifted = params[:starts].present? && params[:starts] != @source.start_date.strftime("%Y-%m")
    if shifted
      @budget = target_month(params[:starts])
      @replacement = @budget.initialized?
    end
    reviewed = shifted && params[:reviewed_start] == params[:starts]
    revision = params[:revision] unless shifted && !reviewed
    @plan = Budget::AllocationPlan.new(@budget, rules, revision:)
    if params[:live]
      @plan.calculate
      render json: { totals: helpers.allocation_totals(@plan), errors: @plan.errors.full_messages }
    elsif params[:preview] || (shifted && !reviewed)
      @changes = @plan.allocation_changes if @plan.calculate
      @schedule = @plan.schedule
      render :edit
    elsif @replacement && params[:replace_month] != @budget.start_date.iso8601
      @plan.calculate
      @plan.errors.add(:base, t("allocation_plans.errors.replace"))
      render :edit, status: :unprocessable_entity
    elsif save_schedule
      redirect_to budget_path(@budget, **budget_owner_query), status: :see_other
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private
    def save_schedule
      Budget.transaction do
        raise ActiveRecord::Rollback unless @plan.save(confirmed: Array(params[:confirmed_releases]))

        @plan.fill_history
        Budget::RolloverCalculator.new(family: @budget.family, user: @budget.user).recompute!
        true
      end
    end

    def target_month(value)
      valid = Budget::AllocationPlan.new(@source).start_options.map(&:last)
      raise ActiveRecord::RecordNotFound unless valid.include?(value)

      first, last = Budget.period_for(Date.iso8601("#{value}-01").change(day: @source.start_date.day), family: Current.family)
      month = Current.family.budgets.find_by(user_id: @source.user_id, start_date: first, end_date: last)
      unless month
        month = @source.dup
        month.assign_attributes(start_date: first, end_date: last, allocation_rules: nil, budgeted_spending: nil, expected_income: nil)
        @source.budget_categories.each do |line|
          copy = line.dup
          copy.category = line.category
          copy.assign_attributes(rolled_over_amount: 0, carried_debt: 0, budgeted_spending: 0)
          month.budget_categories << copy
        end
      end
      month.current_user = Current.user
      month
    end

    def set_budget
      start = Budget.param_to_date(params[:budget_month_year], family: Current.family)
      if params[:live]
        # resolve_budget can bootstrap a new month or refresh stored rules.
        # Editing a field must only read the source month.
        @budget = Budget.find_viewable(params.require(:source_id), user: Current.user)
        raise ActiveRecord::RecordNotFound unless @budget&.to_param == params[:budget_month_year]
      else
        @budget = resolve_budget(start)
      end
      raise ActiveRecord::RecordNotFound unless @budget
      @budget.current_user = Current.user
    end
end
