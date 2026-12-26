require "application_system_test_case"

class AllocationPlansTest < ApplicationSystemTestCase
  test "preview and save a recurring plan starting six months before the current budget" do
    sign_in users(:family_admin)
    page.current_window.resize_to(390, 844)
    source = budgets(:one)
    date = source.start_date.prev_month(6)
    visit edit_budget_allocation_plan_path(source)
    select I18n.l(date, format: :month_year), from: "Start month"
    select "This month and following months", from: "plan_scope"
    fill_in "plan_fixed", with: "5000"
    click_button "Preview amounts"
    assert_text "Plan schedule"
    assert_equal date.strftime("%Y-%m"), find("#starts").value
    click_button "Save plan"
    assert_current_path budget_path(Budget.date_to_param(date))
    assert_equal "repeat", source.family.budgets.find_by!(start_date: date).allocation_rules["scope"]
    assert_nil source.reload.allocation_rules
  end

  test "set a parent ceiling and reserve a fixed child amount on a phone" do
    sign_in users(:family_admin)
    page.current_window.resize_to(390, 844)
    visit edit_budget_allocation_plan_path(budgets(:one))
    fill_in "plan_fixed", with: "2000"
    parent = categories(:food_and_drink)
    child = categories(:subcategory)
    find("input[name='plan[lines][#{parent.id}][value]']").set("1000")
    within find("legend", text: parent.name).ancestor("section") do
      find("summary", text: "Subcategories").click
      find("select[name='plan[lines][#{child.id}][unit]']").select("Fixed amount")
      find("input[name='plan[lines][#{child.id}][value]']").set("600")
    end
    click_button "Preview amounts"
    assert_text "Unassigned $400.00"
    assert_selector "section[aria-live] tbody", text: "$600.00"
    assert_operator page.evaluate_script("document.documentElement.scrollWidth"), :<=, page.evaluate_script("window.innerWidth")
    find("input[name='plan[lines][#{parent.id}][value]']").set("1100")
    assert_text "Your plan changed"
    assert_no_selector "section[aria-live] tbody"
    click_button "Preview amounts"
    assert_text "Unassigned $500.00"
    click_button "Save plan"
    assert_current_path budget_path(budgets(:one))
    assert_equal 1100, budgets(:one).reload.allocated_spending
  end
end
