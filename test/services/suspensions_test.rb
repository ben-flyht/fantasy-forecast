require "test_helper"

class SuspensionsTest < ActiveSupport::TestCase
  # Each match as [ minutes, reds, yellows ], a week apart from the week given.
  def missed(*matches, from: 1)
    Suspensions.new(matches.each_with_index.map do |(minutes, reds, yellows), index|
      Suspensions::Appearance.new(week: from + index, minutes: minutes, reds: reds.to_i, yellows: yellows.to_i)
    end).weeks
  end

  test "a red card explains up to three blanks after it" do
    assert_equal [ 2, 3, 4 ], missed([ 22, 1 ], [ 0 ], [ 0 ], [ 0 ], [ 0 ])
  end

  test "a ban is over once he plays" do
    assert_equal [ 2 ], missed([ 60, 1 ], [ 0 ], [ 90 ], [ 0 ])
  end

  test "a fifth booking explains one blank" do
    assert_equal [ 6 ], missed(*Array.new(5) { [ 90, 0, 1 ] }, [ 0 ], [ 0 ])
  end

  test "a fifth booking after the halfway cut-off carries no ban" do
    assert_empty missed(*Array.new(5) { [ 90, 0, 1 ] }, [ 0 ], from: 16)
  end

  test "a tenth booking explains two blanks" do
    assert_equal [ 21, 22 ], missed(*Array.new(10) { [ 90, 0, 1 ] }, [ 0 ], [ 0 ], [ 0 ], from: 11)
  end

  test "a blank with no card before it is not a ban" do
    assert_empty missed([ 90 ], [ 0 ], [ 0 ])
  end

  test "a week his club had no match does not serve any of his ban" do
    club, opponent = [ 810, 811 ].map { |id| Team.create!(fpl_id: id, name: "Club #{id}", short_name: "C#{id}", code: id) }
    player = Player.create!(first_name: "Sent", last_name: "Off", short_name: "Off", fpl_id: 8110, code: 8110,
                            team: club, position: "forward")
    weeks = (70..73).map { |n| Gameweek.create!(fpl_id: n, name: "Gameweek #{n}", start_time: (80 - n).weeks.ago, is_finished: true) }
    weeks.each_with_index do |week, index|
      Statistic.create!(player: player, gameweek: week, type: "minutes", value: index.zero? ? 30 : 0)
      Match.create!(gameweek: week, home_team: club, away_team: opponent, fpl_id: 8110 + index) unless week.fpl_id == 71
    end
    Statistic.create!(player: player, gameweek: weeks.first, type: "red_cards", value: 1)
    coming = Gameweek.create!(fpl_id: 74, name: "Gameweek 74", start_time: 1.day.from_now)

    assert_equal({ player.id => [ 72, 73 ] }, Suspensions.before(coming, [ player ]))
  end
end
