class AddCarriedDebtToBudgetCategories < ActiveRecord::Migration[8.1]
  def change
    add_column :budget_categories, :carried_debt, :decimal, precision: 19, scale: 4, default: 0, null: false
    add_check_constraint :budget_categories, "carried_debt >= 0 AND (carried_debt = 0 OR rolled_over_amount = 0)", name: "chk_budget_category_carry_direction"
  end
end
