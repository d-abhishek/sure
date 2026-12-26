require "test_helper"

class Budget::ReservationsTest < ActiveSupport::TestCase
  test "only the part of bills outside their own fund reduces available cash" do
    funds = { travel: 550, laptop: 900, car: 600, gifts: 1200 }
    bills = { travel: 200, rent: 550 }
    assert_equal 1200, 5000 - funds.values.sum - Budget::Reservations.uncovered(bills, funds)
    assert_equal 1000, 5000 - funds.values.sum - Budget::Reservations.uncovered({ rent: 750 }, funds)
    assert_equal 50, Budget::Reservations.uncovered({ travel: 600 }, funds)
  end
end
