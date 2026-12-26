require "test_helper"

class ExclusionsTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    sign_in @user = users(:family_admin)
    @entry = create_transaction(name: "Travel refund")
    @rule = exclusion_rule
  end

  test "deleting only leaves previous exclusions available for explicit bulk restore" do
    apply_rule
    get confirm_deletion_rule_path(@rule)
    assert_response :success
    assert_select "button", text: "Delete and undo exclusions"
    delete rule_path(@rule)
    assert @entry.reload.excluded?
    post transactions_bulk_update_path, params: { bulk_update: { entry_ids: [ @entry.id ], restore_exclusions: "1" } }
    refute @entry.reload.excluded?
    assert @entry.locked?(:excluded)
  end

  test "undo restores only the rule's own exclusions and leaves manual overrides in place" do
    manual = create_transaction(name: "Travel refund", excluded: true)
    manual.lock_attr!(:excluded)
    later = create_transaction(name: "Travel refund")
    apply_rule
    assert_equal :rule, @entry.reload.exclusion_source
    later.reload.update!(excluded: false)
    later.update!(excluded: true)
    delete rule_path(@rule, undo_exclusions: "1")
    assert_redirected_to rules_path
    refute @entry.reload.excluded?
    assert manual.reload.excluded?
    assert later.reload.excluded?
  end

  test "overlapping active rules keep an exclusion until the last undo" do
    apply_rule
    other = exclusion_rule
    delete rule_path(@rule, undo_exclusions: "1")
    assert @entry.reload.excluded?
    delete rule_path(other, undo_exclusions: "1")
    refute @entry.reload.excluded?
  end

  test "older rule changes require review and system or unknown exclusions are skipped" do
    @entry.enrich_attribute(:excluded, true, source: "rule")
    unknown = create_transaction(excluded: true)
    manual = create_transaction(excluded: true)
    manual.lock_attr!(:excluded)
    delete rule_path(@rule, undo_exclusions: "1")
    assert @entry.reload.excluded?
    post transactions_bulk_update_path, params: { bulk_update: {
      entry_ids: [ @entry.id, unknown.id, manual.id ], restore_exclusions: "1"
    } }
    refute manual.reload.excluded?
    refute @entry.reload.excluded?
    assert unknown.reload.excluded?
  end

  test "the excluded filter and restore action are available in transactions" do
    apply_rule
    get filters_transactions_path(q: { excluded: "1" }), headers: { "Turbo-Frame" => "transaction-filters" }
    assert_select "input[name='q[excluded]'][checked]"
    get transactions_path(q: { excluded: "1" })
    assert_response :success
    assert_select "button", text: "Restore"
    assert_match "Travel refund", response.body
  end

  private
    def exclusion_rule
      @user.family.rules.create!(resource_type: "transaction", active: true,
        conditions: [ Rule::Condition.new(condition_type: "transaction_name", operator: "like", value: "Travel refund") ],
        actions: [ Rule::Action.new(action_type: "exclude_transaction") ])
    end

    def apply_rule
      @rule.apply
      assert @entry.reload.excluded?
    end
end
