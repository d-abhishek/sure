require "test_helper"

class AllocationPlansControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    sign_in @user = users(:family_admin)
    @budget = budgets(:one)
    @parent = categories(:food_and_drink)
    @child = categories(:subcategory)
    @rules = { basis: "fixed", fixed: "2000", scope: "once", lines: {
      @parent.id => { unit: "percent", value: "50" },
      @child.id => { unit: "fixed", value: "600", carry: "1" }
    } }
  end

  test "live totals include caps without saving or creating a future month" do
    @budget.sync_budget_categories
    @rules[:lines][@child.id][:cap] = "350"
    assert_no_difference [ "Budget.count", "Budget::Revision.count" ] do
      patch budget_allocation_plan_path(@budget), params: { live: "1", source_id: @budget.id,
        starts: @budget.start_date.next_month.strftime("%Y-%m"), plan: @rules }
      assert_response :success
      totals = response.parsed_body.fetch("totals")
      assert_equal "$350.00", totals["amount-#{@child.id}"]
      assert_equal "Unassigned $650.00", totals["left-#{@parent.id}"]
    end
    assert_nil @budget.reload.allocation_rules
  end

  test "live totals report invalid percentages without a stale parent amount" do
    @budget.sync_budget_categories
    @rules[:lines][@parent.id][:value] = "105"
    patch budget_allocation_plan_path(@budget), params: { live: "1", source_id: @budget.id, plan: @rules }
    assert_response :success
    assert_not_empty response.parsed_body.fetch("errors")
    assert_nil response.parsed_body.fetch("totals")["amount-#{@parent.id}"]
  end

  test "estimates are replaced by matching deposits and an old form cannot overwrite a revision" do
    salary = categories(:income)
    @rules.merge!(basis: "expected", description: "Payroll", sources: [ salary.id ])
    create_transaction(category: salary, amount: -900, name: "Other")
    save_plan
    assert_equal 2000, @budget.expected_income
    version = @budget.updated_at.iso8601(6)
    create_transaction(category: salary, amount: -3500, name: "Payroll")
    get budget_path(@budget)
    assert_equal 3500, @budget.reload.expected_income
    patch budget_allocation_plan_path(@budget), params: { plan: @rules, revision: version }
    assert_response :unprocessable_entity
    assert_equal 1, Budget::Revision.where(budget: @budget).count
    get edit_budget_allocation_plan_path(@budget)
    assert_response :success
  end

  test "a complete saved month compares the parent budget once and the dashboard links the remainder" do
    save_plan
    view = SavedView.new(name: "Food", category_ids: [ @parent.id ], period: "custom",
      start_date: @budget.start_date, end_date: @budget.end_date)
    assert view.save_for(@user)
    get saved_view_path(view)
    assert_response :success
    assert_match "Plan used", response.body
    get root_path
    assert_response :success
    assert_select "a", text: "Assign income"
  end

  test "preview lists affected months without creating budgets and stops at the next scheduled plan" do
    @rules.merge!(scope: "repeat", fixed: "4000")
    original = @budget
    @budget = Budget.find_or_bootstrap(@user.family, start_date: original.start_date.next_month(2), user: @user)
    save_plan
    @rules[:fixed] = "2000"
    assert_no_difference [ "Budget.count", "Budget::Revision.count" ] do
      patch budget_allocation_plan_path(original), params: { plan: @rules, preview: "1" }
    end
    assert_response :success
    assert_select "li", text: /Proposed budget income/, count: 2
    assert_match "Scheduled plan resumes here", response.body
    assert_nil original.reload.allocation_rules
  end

  test "start six months earlier fills gaps but preserves this month's existing budget" do
    @rules[:scope] = "repeat"
    date = @budget.start_date.prev_month(6)
    original = @budget.budgeted_spending
    start = date.strftime("%Y-%m")
    assert_no_difference "Budget.count" do
      patch budget_allocation_plan_path(@budget), params: { plan: @rules, starts: start, preview: "1" }
      assert_response :success
      assert_select "input[name=reviewed_start][value=?]", start
    end
    patch budget_allocation_plan_path(@budget), params: { plan: @rules, starts: start, reviewed_start: start, revision: "new" }
    assert_response :redirect
    assert_equal 1000, @user.family.budgets.find_by!(start_date: date).allocated_spending
    assert_equal 1000, @user.family.budgets.find_by!(start_date: date.next_month(4)).allocated_spending
    assert_equal original, @budget.reload.budgeted_spending
  end

  test "start next June without changing the source month" do
    @rules[:scope] = "repeat"
    date = @budget.start_date.next_month(6)
    start = date.strftime("%Y-%m")
    patch budget_allocation_plan_path(@budget), params: { plan: @rules, starts: start, reviewed_start: start, revision: "new" }
    assert_response :redirect
    assert_nil @budget.reload.allocation_rules
    assert_equal 1000, @user.family.budgets.find_by!(start_date: date).allocated_spending
    patch budget_allocation_plan_path(@budget), params: { plan: @rules, starts: start, reviewed_start: start }
    assert_response :unprocessable_entity
    assert_select "input[name=replace_month]"
  end

  test "preview shows child changes without charging the parent twice or persisting the edit" do
    save_plan
    @rules[:lines][@child.id][:value] = "550"
    assert_no_difference "Budget::Revision.count" do
      patch budget_allocation_plan_path(@budget), params: { plan: @rules, preview: "1" }
    end
    assert_response :success
    assert_select "section[aria-live] table tbody tr", count: 1 do
      assert_select "th", text: @child.display_name_with_parent
      assert_select "td", text: "$600.00"
      assert_select "td", text: "$550.00"
    end
    assert_equal 600, @budget.reload.budget_categories.find_by!(category: @child).budgeted_spending
  end

  test "a range stops on the selected month and protects manual budgets" do
    first = @budget.start_date
    @rules.merge!(scope: "range", through: first.next_month.strftime("%Y-%m"))
    save_plan
    assert_equal 1000, @budget.allocated_spending
    assert_equal 1000, @user.family.budgets.find_by!(start_date: first.next_month).allocated_spending
    @rules[:fixed] = "4000"
    patch budget_allocation_plan_path(@budget), params: { plan: @rules }
    assert_response :unprocessable_entity
    assert_equal 1000, @budget.reload.allocated_spending
  end

  test "preview and save a fixed ceiling without double counting a child" do
    get edit_budget_allocation_plan_path(@budget)
    assert_response :success
    patch budget_allocation_plan_path(@budget), params: { plan: @rules, preview: "1" }
    assert_response :success
    assert_nil @budget.reload.allocation_rules
    save_plan
    assert_equal 1000, @budget.allocated_spending
    assert_equal 600, @budget.budget_categories.find_by!(category: @child).budgeted_spending
    get budget_path(@budget)
    assert_response :success
    @rules[:lines][@child.id][:value] = "1100"
    patch budget_allocation_plan_path(@budget), params: { plan: @rules }
    assert_response :unprocessable_entity
    assert_equal 600, @budget.reload.budget_categories.find_by!(category: @child).budgeted_spending
  end

  test "selected income ignores rewards and refreshes when salary changes" do
    salary = categories(:income)
    create_transaction(category: salary, amount: -3000)
    create_transaction(category: categories(:one), amount: -500)
    @rules.merge!(basis: "selected", sources: [ salary.id ])
    save_plan
    assert_equal 3000, @budget.expected_income
    create_transaction(category: salary, amount: -1000)
    get budget_path(@budget)
    assert_equal 2000, @budget.reload.allocated_spending
  end

  test "a one-month exception keeps the following recurring month intact" do
    @rules[:scope] = "repeat"
    save_plan
    first = @budget.start_date
    @budget = Budget.find_or_bootstrap(@user.family, start_date: first.next_month, user: @user)
    assert_equal 1000, @budget.allocated_spending
    @rules.merge!(scope: "once", fixed: "3000")
    save_plan
    assert_equal 1500, @budget.allocated_spending
    later = Budget.find_or_bootstrap(@user.family, start_date: first.next_month(2), user: @user)
    assert_equal 1000, later.allocated_spending
  end

  test "an unopened month contributes to rollover without becoming a template" do
    @rules[:scope] = "repeat"
    save_plan
    later = Budget.find_or_bootstrap(@user.family, start_date: @budget.start_date.next_month(2), user: @user)
    assert_equal 1200, later.budget_categories.find_by!(category: @child).rolled_over_amount
    @rules[:fixed] = "3000"
    save_plan
    later = Budget.find_or_bootstrap(@user.family, start_date: later.start_date, user: @user)
    assert_equal 1500, later.allocated_spending
  end

  test "a temporary edit to the first month preserves its recurring template" do
    @rules[:scope] = "repeat"
    save_plan
    @rules.merge!(scope: "once", fixed: "4000")
    save_plan
    later = Budget.find_or_bootstrap(@user.family, start_date: @budget.start_date.next_month, user: @user)
    assert_equal 1000, later.allocated_spending
  end

  test "bonus rules split secondary income without increasing salary percentages" do
    salary = categories(:income)
    rewards = categories(:one)
    create_transaction(category: salary, amount: -3000)
    create_transaction(category: rewards, amount: -500)
    @rules.merge!(basis: "selected", sources: [ salary.id ], extras: [
      { source: rewards.id, target: @child.id, percent: "80" },
      { source: rewards.id, target: @parent.id, percent: "20" }
    ])
    save_plan
    assert_equal 3500, @budget.expected_income
    assert_equal 2000, @budget.allocated_spending
    assert_equal 1000, @budget.budget_categories.find_by!(category: @child).budgeted_spending
    @rules[:extras].first[:percent] = "90"
    patch budget_allocation_plan_path(@budget), params: { plan: @rules }
    assert_response :unprocessable_entity
  end

  test "capped contributions free room in the parent and preserve existing savings" do
    @rules.merge!(scope: "repeat", fixed: "5000")
    @rules[:lines][@child.id].merge!(value: "1950", target: "2500")
    save_plan
    @budget = Budget.find_or_bootstrap(@user.family, start_date: @budget.start_date.next_month, user: @user)
    @rules[:lines][@child.id].merge!(value: "100", cap: "2000")
    save_plan
    row = @budget.budget_categories.find_by!(category: @child)
    assert_equal 1950, row.rolled_over_amount
    assert_equal 50, row.budgeted_spending
    get budget_budget_category_path(@budget, row)
    assert_response :success
    assert_match "Fund history and spending", response.body
    assert_match "$1,950.00", response.body
    assert_equal 2500, @budget.allocated_spending
    @rules[:lines][@child.id][:cap] = "1000"
    save_plan
    assert_equal 1950, row.reload.rolled_over_amount
    assert_equal 0, row.budgeted_spending
    get budget_path(@budget)
    assert_response :success
  end

  test "ending a fund requires confirmation for that exact balance" do
    @rules[:scope] = "repeat"
    save_plan
    @budget = Budget.find_or_bootstrap(@user.family, start_date: @budget.start_date.next_month, user: @user)
    @rules[:scope] = "once"
    @rules[:lines][@child.id][:unit] = "shared"
    patch budget_allocation_plan_path(@budget), params: { plan: @rules }
    assert_response :unprocessable_entity
    assert_equal 600, @budget.reload.budget_categories.find_by!(category: @child).rolled_over_amount
    key = css_select("input[name='confirmed_releases[]']").sole["value"]
    patch budget_allocation_plan_path(@budget), params: { plan: @rules, confirmed_releases: [ key ] }
    assert_redirected_to budget_path(@budget)
    assert_equal 0, @budget.reload.budget_categories.find_by!(category: @child).rolled_over_amount
  end

  test "planned budgets have one editor and a single household cash estimate" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    save_plan
    get budget_path(@budget)
    assert_response :success
    assert_select "a[href=?]", edit_budget_allocation_plan_path(@budget), count: 1
    assert_select "a[href=?]", edit_budget_path(@budget), count: 0
    assert_select "a[href=?]", budget_budget_categories_path(@budget), count: 0
    assert_select "h2", text: I18n.t("allocation_plans.free"), count: 1
    assert_select "h2", text: I18n.t("budgets.available_cash.heading"), count: 0
    assert_select "a[href=?]", goals_path
  end

  test "a child can carry overspending without increasing the parent" do
    create_transaction(category: @child, amount: 650)
    @rules[:scope] = "repeat"
    @rules[:lines][@child.id][:deficit] = "1"
    save_plan
    later = Budget.find_or_bootstrap(@user.family, start_date: @budget.start_date.next_month, user: @user)
    assert_equal(-50, later.budget_categories.find_by!(category: @child).rolled_over_amount)
    get budget_path(later)
    assert_response :success
    assert_select "h2", text: "Funds"
  end

  private
    def save_plan
      patch budget_allocation_plan_path(@budget), params: { plan: @rules }
      assert_redirected_to budget_path(@budget)
      @budget.reload
    end
end
