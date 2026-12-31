# Which weeks a player sat out because he was banned.
#
# A ban and a benching look the same in the minutes: nought. They mean opposite
# things. A benched man has lost his place and a banned one is walking back into
# it, so a ban read as a benching marks a regular down in exactly the week he
# returns. Thiago served three matches for a red card and was forecast forty-five
# minutes on his return. He played ninety.
#
# FPL does not publish the bans a player has served, only the cards he was shown,
# so they are worked out from those. A red card is up to three matches, a fifth
# booking is one and a tenth is two, and the ban is over the moment he plays.
class Suspensions
  Appearance = Struct.new(:week, :minutes, :reds, :yellows, keyword_init: true)

  RED_CARD = 3

  # Bookings to the ban, each only counting if reached by that week.
  BOOKINGS = { 5 => { by: 19, matches: 1 }, 10 => { by: 32, matches: 2 } }.freeze

  READINGS = { "minutes" => :minutes, "red_cards" => :reds, "yellow_cards" => :yellows }.freeze

  # => { player_id => [ gameweek fpl_id, ... ] }, for players who have missed any.
  def self.before(gameweek, players)
    finished = Gameweek.finished.where(fpl_id: ...gameweek.fpl_id)
    club_weeks = weeks_played(finished)
    records = carded_records(Statistic.where(player: players).joins(:gameweek).merge(finished))

    players.to_h { |player| [ player.id, served(records[player.id], club_weeks[player.team_id]) ] }.compact_blank
  end

  # A week his club had no match is not a match of his ban served.
  def self.served(record, club_weeks)
    new(record.to_h.slice(*club_weeks).map { |week, reading| Appearance.new(week: week, **reading) }).weeks
  end

  # What everybody who has been shown a card did in each week, as
  # { player_id => { week => { minutes:, reds:, yellows: } } }.
  def self.carded_records(statistics)
    carded = statistics.where(type: %w[red_cards yellow_cards], value: 1..).distinct.pluck(:player_id)

    statistics.where(player_id: carded, type: READINGS.keys).pluck(:player_id, "gameweeks.fpl_id", :type, :value)
              .each_with_object({}) do |(player_id, week, type, value), records|
                reading = (records[player_id] ||= {})[week] ||= { minutes: 0, reds: 0, yellows: 0 }
                reading[READINGS.fetch(type)] = value.to_i
              end
  end

  def self.weeks_played(gameweeks)
    Match.joins(:gameweek).merge(gameweeks).pluck("gameweeks.fpl_id", :home_team_id, :away_team_id)
         .each_with_object(Hash.new { |all, id| all[id] = Set.new }) do |(week, *teams), all|
           teams.each { |team_id| all[team_id] << week }
         end
  end
  private_class_method :served, :carded_records, :weeks_played

  def initialize(appearances)
    @appearances = appearances.sort_by(&:week)
  end

  def weeks
    @appearances.each_with_index.flat_map { |appearance, index| served_after(index, ban_for(appearance, index)) }.uniq
  end

  private

  def served_after(index, matches)
    @appearances.drop(index + 1).first(matches).take_while { |appearance| appearance.minutes.zero? }.map(&:week)
  end

  def ban_for(appearance, index)
    return RED_CARD if appearance.reds.positive?

    total = @appearances.first(index + 1).sum(&:yellows)
    before = total - appearance.yellows
    _, ban = BOOKINGS.find { |bookings, rule| before < bookings && total >= bookings && appearance.week <= rule[:by] }
    ban ? ban[:matches] : 0
  end
end
