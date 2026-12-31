require "test_helper"

class ComebackTest < ActiveSupport::TestCase
  test "a regular back from two or more missed matches is on his way back" do
    comeback = Comeback.from([ 90, 60, 90, 0, 0, 20, 45 ])

    assert_in_delta 80 / 90.0, comeback.share
    assert_equal 2, comeback.matches
  end

  test "one missed match is a rest" do
    assert_nil Comeback.from([ 90, 90, 90, 0, 45 ])
  end

  test "a man still out is not on his way back yet" do
    assert_nil Comeback.from([ 90, 90, 90, 0, 0, 0 ])
  end

  test "a substitute who returns is still a substitute" do
    assert_nil Comeback.from([ 20, 15, 30, 0, 0, 20 ])
  end

  test "an earlier blank does not stop him having been a regular" do
    assert_equal 1, Comeback.from([ 90, 0, 71, 90, 0, 0, 0, 28 ]).matches
  end

  test "once he has been back for six matches his record speaks for itself" do
    assert Comeback.from([ 90, 90, 90, 0, 0, *Array.new(6, 30) ])
    assert_nil Comeback.from([ 90, 90, 90, 0, 0, *Array.new(7, 30) ])
  end

  test "weeks his club had no match are not matches he missed" do
    club, opponent = [ 820, 821 ].map { |id| Team.create!(fpl_id: id, name: "Club #{id}", short_name: "C#{id}", code: id) }
    player = Player.create!(first_name: "Never", last_name: "Away", short_name: "Away", fpl_id: 8210, code: 8210,
                            team: club, position: "forward")
    [ 90, 90, 90, 0, 0, 30 ].each_with_index do |minutes, index|
      week = Gameweek.create!(fpl_id: 60 + index, name: "Gameweek #{60 + index}", start_time: (20 - index).weeks.ago, is_finished: true)
      Statistic.create!(player: player, gameweek: week, type: "minutes", value: minutes)
      Match.create!(gameweek: week, home_team: club, away_team: opponent, fpl_id: 8210 + index) unless index == 4
    end
    coming = Gameweek.create!(fpl_id: 66, name: "Gameweek 66", start_time: 1.day.from_now)

    assert_empty Comeback.before(coming, [ player ])
  end
end
