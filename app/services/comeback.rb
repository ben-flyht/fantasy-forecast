# A regular who has just returned from a spell out of the side.
#
# His first matches back are short ones, and read as a record of who he is they
# say he has become a substitute. What he played before he was out says more
# about where he is heading, so both are kept: how much of a match he used to
# play, and how many matches he has had to work back up to it.
#
# FPL's fitness flags are not kept from season to season, so an injury is not told
# apart from losing his place. Who believes in him is a better guide to that, and
# ExpectedPoints asks the crowd. See ExpectedPoints#working_back.
class Comeback
  # Matches missed in a row before it is a spell out and not a rest.
  SPELL = 2

  # What makes a man a regular: an hour a match over his last three before it.
  EVIDENCE = 3
  REGULAR_MINUTES = 60

  # Matches back after which his recent record speaks for itself.
  WINDOW = 6

  attr_reader :share, :matches

  # => { player_id => Comeback }, for players who are on their way back.
  def self.before(gameweek, players)
    finished = Gameweek.finished.where(fpl_id: ...gameweek.fpl_id)
    club_weeks = Match.weeks_by_team(finished)
    minutes = minutes_by_week(players, finished)

    players.to_h do |player|
      [ player.id, from(minutes[player.id].slice(*club_weeks[player.team_id].sort).values) ]
    end.compact
  end

  def self.minutes_by_week(players, gameweeks)
    Statistic.where(player: players, type: "minutes").joins(:gameweek).merge(gameweeks)
             .pluck(:player_id, "gameweeks.fpl_id", :value)
             .each_with_object(Hash.new { |all, id| all[id] = {} }) do |(player_id, week, value), all|
               all[player_id][week] = value.to_f
             end
  end
  private_class_method :minutes_by_week

  # Reads a player's minutes in every match his club has played, oldest first.
  # Nil where he has not been away, has not returned, or was no regular before.
  def self.from(minutes)
    returned = (SPELL...minutes.size).to_a.reverse.find { |index| return_at?(minutes, index) }
    return if returned.nil? || minutes.size - returned > WINDOW

    new(share: average_before(minutes.first(returned)) / ExpectedPoints::FULL_MATCH, matches: minutes.size - returned)
  end

  def self.return_at?(minutes, index)
    minutes[index].positive? && minutes[index - SPELL, SPELL].all?(&:zero?) && regular?(minutes.first(index))
  end

  def self.regular?(minutes)
    minutes.count(&:positive?) >= EVIDENCE && average_before(minutes) >= REGULAR_MINUTES
  end

  def self.average_before(minutes)
    minutes.select(&:positive?).last(EVIDENCE).sum / EVIDENCE.to_f
  end
  private_class_method :return_at?, :regular?, :average_before

  def initialize(share:, matches:)
    @share = [ share, 1.0 ].min
    @matches = matches
  end
end
