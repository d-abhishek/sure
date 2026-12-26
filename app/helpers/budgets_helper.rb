module BudgetsHelper
  # Forwards the current `owner` param (if any) so links generated while
  # viewing the household budget or a shared member's budget keep pointing
  # at that same budget instead of silently resetting to "mine". Defined
  # here (rather than only in BudgetOwnership) so it's available to any view
  # context, including isolated view tests that render budget partials
  # without a full BudgetsController/BudgetCategoriesController/
  # PlansController request cycle.
  def budget_owner_query
    params[:owner].present? ? { owner: params[:owner] } : {}
  end

  def budget_has_over_budget?(budget)
    return false unless budget.initialized?

    budget.budget_categories.any?(&:any_over_budget?) || budget.uncategorized_budget_category.any_over_budget?
  end

  def budget_categories_view_state(budget)
    @budget_categories_view_state ||= {}
    @budget_categories_view_state[budget.object_id] ||= build_budget_categories_view_state(budget)
  end

  private

    def build_budget_categories_view_state(budget)
      uncategorized_budget_category = budget.uncategorized_budget_category
      all_category_groups = BudgetCategory::Group.for(budget.budget_categories)

      over_budget_groups = []
      on_track_groups = []
      all_category_groups.each do |group|
        unless budget.initialized?
          on_track_groups << group
          next
        end

        parent = group.budget_category
        children = group.budget_subcategories.select do |child|
          child.actual_spending.positive? || (!child.inherits_parent_budget? && child.budgeted?)
        end
        # A child can exceed its own limit while the parent still has room.
        # Keep the whole breakdown together, without changing either limit.
        over = parent.any_over_budget? || children.any? { |child| !child.inherits_parent_budget? && child.any_over_budget? }
        next unless over || parent.visible_on_track? || children.any?

        destination = over ? over_budget_groups : on_track_groups
        destination << BudgetCategory::Group.new(parent, children.sort_by { |child| [ -child.actual_spending, child.name ] })
      end

      show_over_budget_uncategorized = budget.initialized? && uncategorized_budget_category.any_over_budget?
      over_budget_count = over_budget_groups.size + (show_over_budget_uncategorized ? 1 : 0)
      show_on_track_uncategorized = all_category_groups.any? && (!budget.initialized? || uncategorized_budget_category.on_track?)
      on_track_count = on_track_groups.size + (show_on_track_uncategorized ? 1 : 0)
      visible_expenses_empty = on_track_count.zero?

      {
        uncategorized_budget_category: uncategorized_budget_category,
        visible_expenses_empty: visible_expenses_empty,
        over_budget_groups: over_budget_groups,
        show_over_budget_uncategorized: show_over_budget_uncategorized,
        over_budget_count: over_budget_count,
        on_track_groups: on_track_groups,
        show_on_track_uncategorized: show_on_track_uncategorized,
        on_track_count: on_track_count
      }
    end
end
