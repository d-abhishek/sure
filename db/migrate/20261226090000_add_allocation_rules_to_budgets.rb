class AddAllocationRulesToBudgets < ActiveRecord::Migration[8.1]
  def change
    add_column :budgets, :allocation_rules, :jsonb
  end
end
