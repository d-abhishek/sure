class Budget::Revision < ApplicationRecord
  self.table_name = "budget_revisions"

  belongs_to :budget
  belongs_to :user, optional: true
end
