require "application_system_test_case"

class ExclusionWorkflowsTest < ApplicationSystemTestCase
  include EntriesTestHelper

  setup do
    @user = users(:family_admin)
    sign_in @user
    @entry = create_transaction(name: "Travel refund")
    @rule = @user.family.rules.create!(name: "Skip travel", resource_type: "transaction",
      conditions: [ Rule::Condition.new(condition_type: "transaction_name", operator: "like", value: "Travel refund") ],
      actions: [ Rule::Action.new(action_type: "exclude_transaction") ])
    @rule.apply
  end

  test "delete a rule and undo its exclusions from the rule menu" do
    visit rules_path
    find("#rule_#{@rule.id} button[aria-haspopup]").click
    find("a[href='#{confirm_deletion_rule_path(@rule)}']").click
    assert_text "1 transaction is linked"
    click_button "Delete and undo exclusions"
    assert_text "Restored 1 transaction"
    refute @entry.reload.excluded?
  end

  test "filter and explicitly confirm a selected restore" do
    visit transactions_path
    find("#transaction-filters-button").click
    within "#transaction-filters-menu" do
      click_on "Status"
      check "Excluded from budgets and reports"
      click_on "Apply"
    end
    assert_selector "#transaction-search-filters", text: "Excluded from budgets and reports"
    find("input[data-id='#{@entry.id}'][data-bulk-select-target='row']").click
    click_button "Restore"
    within "dialog[open]" do
      assert_text "Restore selected transactions?"
      click_button "Restore"
    end
    assert_text "Restored 1 transaction"
    refute @entry.reload.excluded?
  end
end
