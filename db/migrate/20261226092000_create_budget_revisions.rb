class CreateBudgetRevisions < ActiveRecord::Migration[8.1]
  def change
    create_table :budget_revisions, id: :uuid do |t|
      t.references :budget, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.references :user, type: :uuid, foreign_key: { on_delete: :nullify }
      t.jsonb :previous, null: false
      t.jsonb :proposed, null: false
      t.timestamps
    end
  end
end
