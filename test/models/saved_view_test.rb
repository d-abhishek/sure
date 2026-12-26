require "test_helper"

class SavedViewTest < ActiveSupport::TestCase
  test "rolling dates include today and advance without editing the saved view" do
    family = Struct.new(:local_date).new(Date.new(2026, 12, 26))
    view = SavedView.new(period: "30")
    assert_equal "2026-11-27", view.filters(family)[:start_date]
    family.local_date += 1
    assert_equal "2026-11-28", view.filters(family)[:start_date]
    assert_equal "2026-12-27", view.filters(family)[:end_date]
  end

  test "moving a view respects list boundaries and preserves other preferences" do
    user = users(:family_admin)
    user.with_locked_preferences { |prefs| prefs["section_order"] = [ "accounts" ] }
    home = SavedView.new(name: "Home")
    travel = SavedView.new(name: "Travel")
    assert home.save_for(user)
    assert travel.save_for(user)
    travel.move_for(user, "up")
    travel.move_for(user, "up")
    assert_equal [ "Travel", "Home" ], SavedView.for_user(user.reload).map(&:name)
    assert_equal [ "accounts" ], user.preferences["section_order"]
  end

  test "custom ranges require both dates in order" do
    view = SavedView.new(name: "Travel", period: "custom", start_date: "2026-06-02")
    assert_not view.valid?
    view.end_date = "2026-06-01"
    assert_not view.valid?
    view.end_date = view.start_date
    assert view.valid?
  end

  test "subcategories are optional and overlapping selections are deduplicated" do
    family = users(:family_admin).family
    parent = categories(:food_and_drink).id
    child = categories(:subcategory).id
    view = SavedView.new(category_ids: [ parent ])
    assert_includes view.filters(family)[:category_ids], child
    view.category_ids = [ parent, child ]
    assert_equal 1, view.filters(family)[:category_ids].count(child)
    view.descendants = false
    view.category_ids = [ parent ]
    assert_equal [ parent ], view.filters(family)[:category_ids]
  end
end
