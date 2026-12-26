require "test_helper"

class SavedViewsControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    sign_in @user = users(:family_admin)
  end

  test "saved views are reachable directly from reports and link back" do
    get reports_path
    assert_response :success
    assert_select "a[href=?]", saved_views_path, text: I18n.t("saved_views.title")
    get saved_views_path
    assert_response :success
    assert_select "a[href=?]", reports_path, text: I18n.t("reports.index.title")
  end

  test "save, temporarily switch periods, edit and delete without touching other preferences" do
    get new_saved_view_path
    assert_response :success
    post saved_views_path, params: { saved_view: { name: "Home", pinned: "1", category_ids: [ "", categories(:food_and_drink).id ] } }
    view = SavedView.for_user(@user.reload).sole
    assert_redirected_to saved_view_path(view)
    assert view.pinned
    get saved_view_path(view, period: "30")
    assert_response :success
    assert_select "a[href=?]", entry_path(entries(:transaction))
    get summary_saved_view_path(view)
    assert_response :success
    assert_select "turbo-frame#saved_view_summary_#{view.id}"
    assert_equal "90", SavedView.for_user(@user.reload).sole.period
    patch saved_view_path(view), params: { saved_view: { name: "Housing" } }
    assert_equal "Housing", SavedView.for_user(@user.reload).sole.name
    delete saved_view_path(view)
    assert_empty SavedView.for_user(@user.reload)
  end

  test "preview excludes selected categories without saving" do
    id = entries(:transaction).entryable.category_id
    post saved_views_path, params: { preview: "1", saved_view: { name: "Test", category_ids: [ id ], excluded_categories: [ id ] } }
    assert_response :success
    assert_match "0 matching entries", response.body
    assert_empty SavedView.for_user(@user.reload)
  end

  test "contribution labels count independently or once per linked transfer within the chosen accounts" do
    incoming = entries(:transfer_in)
    outgoing = entries(:transfer_out)
    transfers(:one).update_column(:status, "confirmed")
    incoming.entryable.update!(investment_activity_label: "Contribution", kind: "funds_movement")
    outgoing.entryable.update!(kind: "investment_contribution")
    deposit = create_transaction(amount: -80)
    deposit.entryable.update!(investment_activity_label: "Contribution")
    create_transaction(amount: -40).entryable.update!(investment_activity_label: "Dividend")
    create_transaction(amount: 50).entryable.update!(investment_activity_label: "Buy")
    view = SavedView.new(name: "Investments", measure: "contributions", period: "all")
    assert view.save_for(@user)
    get saved_view_path(view)
    assert_response :success
    assert_select "a[href=?]", entry_path(deposit)
    assert_select "a[href=?]", entry_path(outgoing)
    assert_select "a[href=?]", entry_path(incoming), count: 0
    assert_match "$180.00", response.body
    view.account_ids = [ incoming.account_id ]
    assert view.save_for(@user)
    get saved_view_path(view)
    assert_select "a[href=?]", entry_path(incoming)
    assert_match "$100.00", response.body
  end

  test "investment contributions combine categorized payments and outgoing transfers once" do
    category = @user.family.investment_contributions_category
    payment = create_transaction(category:, amount: 125)
    transfer = create_transaction(category:, amount: 250, kind: "investment_contribution")
    create_transaction(category:, amount: -250, kind: "investment_contribution")
    create_transaction(category:, amount: 800, excluded: true)
    create_transaction(category: categories(:food_and_drink), amount: 300)
    view = SavedView.new(name: "Contribution history", measure: "contributions", period: "all")
    assert view.save_for(@user)
    get saved_view_path(view)
    assert_response :success
    assert_select "a[href=?]", entry_path(payment)
    assert_select "a[href=?]", entry_path(transfer), count: 1
    assert_match "$375.00", response.body
    get summary_saved_view_path(view)
    assert_match "$375.00", response.body
  end

  test "investment views isolate the outgoing contribution leg" do
    entry = entries(:transaction)
    entry.entryable.update!(kind: "investment_contribution")
    view = SavedView.new(name: "Investments", measure: "contributions", period: "all")
    assert view.save_for(@user)
    get saved_view_path(view)
    assert_response :success
    assert_select "a[href=?]", entry_path(entry)
    assert_select "progress"
    get saved_view_path(view, category: entry.entryable.category_id)
    assert_response :success
    get saved_view_path(view, category: SecureRandom.uuid)
    assert_response :not_found
  end

  test "another household member cannot open a private view" do
    view = SavedView.new(name: "Travel")
    assert view.save_for(users(:family_member))
    get saved_view_path(view)
    assert_response :not_found
    get summary_saved_view_path(view)
    assert_response :not_found
  end

  test "missing categories cannot widen a saved search" do
    post saved_views_path, params: { saved_view: { name: "Gone", category_ids: [ SecureRandom.uuid ] } }
    assert_response :unprocessable_entity
    assert_empty SavedView.for_user(@user.reload)
  end
end
