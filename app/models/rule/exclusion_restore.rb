# Restore only exclusions with evidence of a rule or manual change. Unmarked
# exclusions may be imported, converted trades or system bookkeeping.
class Rule::ExclusionRestore
  def initialize(user, rule: nil)
    @user = user
    @rule = rule
  end

  def candidates
    history = DataEnrichment.rule.where(enrichable_type: "Entry", attribute_name: "excluded", value: true)
    history = history.where("metadata ->> 'rule_id' = ?", @rule.id) if @rule
    entries = @user.family.entries.where(entryable_type: "Transaction", excluded: true,
      account_id: Account.writable_by(@user).select(:id)).excluding_split_parents
    tracked = entries.where(id: history.select(:enrichable_id))
    if @rule
      tracked.where.not(Arel.sql("entries.locked_attributes ? 'excluded'"))
    else
      tracked.or(entries.where(Arel.sql("entries.locked_attributes ? 'excluded'")))
    end
  end

  def restore!(ids: nil)
    Entry.transaction do
      key = Rule::Runner.advisory_lock_key(@user.family_id)
      raise Rule::Runner::LockBusy unless Entry.connection.select_value("SELECT pg_try_advisory_xact_lock(#{key})")

      scope = candidates
      scope = scope.where(id: ids) unless @rule
      locked = Entry.lock_for_bulk_update!(scope.pluck(:id))
      rows = candidates.where(id: locked.map(&:id)).includes(:entryable).to_a
      rows.reject! { |entry| entry.auto_excluded_pending? || entry.entryable.pending? }
      rows = protect_other_rules(rows) if @rule && rows.any?

      rows.count do |entry|
        attrs = { excluded: false }
        # A manual bulk edit has the same priority as the single-entry toggle.
        unless @rule
          attrs[:locked_attributes] = entry.locked_attributes.merge("excluded" => Time.current)
          attrs[:user_modified] = true
        end
        entry.update!(attrs)
      end
    end
  end

  private
    def protect_other_rules(rows)
      ids = rows.map(&:entryable_id)
      others = @user.family.rules.where(active: true).where.not(id: @rule.id)
        .joins(:actions).where(rule_actions: { action_type: "exclude_transaction" }).distinct.ordered
      history = DataEnrichment.rule.where(enrichable_type: "Entry", attribute_name: "excluded")
      others.each do |other|
        matches = other.matching_scope(within_ids: ids).pluck(:id).to_set
        covered = rows.select { |entry| matches.include?(entry.entryable_id) }
        next if covered.empty?

        # The next matching rule now owns this exclusion, so its undo can
        # subsequently release it without touching any manually excluded row.
        history.where(enrichable_id: covered.map(&:id)).update_all(metadata: { rule_id: other.id })
        rows -= covered
        ids -= matches.to_a
        break if ids.empty?
      end
      rows
    end
end
