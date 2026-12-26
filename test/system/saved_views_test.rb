require "application_system_test_case"

class SavedViewsTest < ApplicationSystemTestCase
  test "find a contribution category on a phone" do
    user = users(:family_admin)
    category = user.family.investment_contributions_category
    sign_in user
    page.current_window.resize_to(390, 844)
    visit new_saved_view_path
    select "Investment contributions", from: "Track"
    assert_text "Includes outgoing investment transfers"
    fill_in "Find a category", with: "invest"
    check category.display_name
    assert_no_text categories(:food_and_drink).display_name
    assert_operator page.evaluate_script("document.documentElement.scrollWidth"), :<=, page.evaluate_script("window.innerWidth")
  end

  test "save a category view, reopen its pin and change the period temporarily" do
    sign_in users(:family_admin)
    visit saved_views_path
    click_link "New view"
    fill_in "View name", with: "Food budget"
    check "Pin to dashboard"
    check categories(:food_and_drink).display_name
    assert_no_selector "#saved_view_start_date", visible: true
    select "Custom dates", from: "Period"
    assert_selector "#saved_view_start_date", visible: true
    select "Last 90 days", from: "Period"
    click_button "Preview results"
    assert_text "matching entries"
    assert_empty SavedView.for_user(users(:family_admin).reload)
    click_button "Save view"
    assert_selector "h1", text: "Food budget"
    assert_text entries(:transaction).name

    visit root_path
    assert_selector "turbo-frame[id^='saved_view_summary_']", text: /10/
    click_link "Food budget"
    click_link "Last 30 days"
    assert_selector "nav a[aria-current='true']", text: "Last 30 days"
    click_link "Edit view"
    assert_equal "90", find("#saved_view_period").value
    assert_checked_field "Pin to dashboard"
  end
end
