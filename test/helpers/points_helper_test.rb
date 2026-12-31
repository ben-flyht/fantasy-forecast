require "test_helper"

class PointsHelperTest < ActionView::TestCase
  setup do
    Match.destroy_all
    Forecast.destroy_all
    Gameweek.destroy_all
    (1..6).each do |week|
      Gameweek.create!(fpl_id: week, name: "Gameweek #{week}", start_time: week.weeks.from_now, is_next: week == 1)
    end
  end

  test "a score is given as what it comes to a week, however far ahead it looks" do
    assert_equal "7.1", weekly_points(7.07, "gameweek")
    assert_equal "6.0", weekly_points(30.0, "upcoming")
    assert_equal "5.0", weekly_points(30.0, "season")
    assert_equal "—", weekly_points(nil, "season")
  end

  test "only a score read back to a week says so" do
    assert_equal "expected points", points_unit("gameweek")
    assert_equal "expected points a week", points_unit("upcoming")
  end

  test "a squad is worth what its eleven come to in a week" do
    assert_equal 58, squad_points(Squad.new(horizon: "gameweek", expected_points: 58.25))
    assert_equal 60, squad_points(Squad.new(horizon: "upcoming", expected_points: 301.0))
  end
end
