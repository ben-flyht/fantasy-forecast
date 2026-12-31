# The record underneath the answer: the numbers on a player that a manager most
# weighs a trade on, laid out so two sides can be read across.
#
# Not a forecast — the cards above are the forecast. This is what has actually
# happened: rates per 90, season totals and current form, each row labelled with
# what it is so a per-90 rate is never mistaken for a total.
#
# Only figures the forecast reads are here. A row it ignores looks like a reason for
# the pick and is not one: goals are left to expected goals, and clean sheets to the
# goals a side is expected to concede. See ExpectedPoints::STAT_TYPES.
#
# Where this season has not filled a figure in yet the record is last season's, and
# a row FPL kept only for this season simply waits until the season provides it. A
# side is worth what its players do between them, so the numbers are summed.
class ComparisonStats < ApplicationService
  # `this`/`last` are the stored figures for each season; `last` is nil where there is
  # no last-season equivalent. `better` says which way is good. `format` is how the
  # figure reads — a rate to two places, a total whole, an index to one.
  Stat = Struct.new(:this, :last, :term, :better, :format, :paid, keyword_init: true)

  Reading = Struct.new(:value, :text, keyword_init: true)

  Row = Struct.new(:term, :left, :right, :leader, :shares, keyword_init: true) do
    def label = term.label
  end

  Group = Struct.new(:title, :rows, keyword_init: true)

  # Read down in the order a manager weighs it: form and minutes first, then
  # attacking output, then defence, then bonus. A row nobody has, that is nought on
  # both sides, or that FPL pays nobody on either side for, is not drawn.
  UNDERLYING = [
    Stat.new(this: "form", last: nil, term: :form, better: :high, format: :one),
    Stat.new(this: "season_minutes", last: "last_season_minutes", term: :minutes, better: :high, format: :whole),

    Stat.new(this: "expected_goals_per_90", last: "last_season_expected_goals_per_90",
             term: :expected_goals_per_90, better: :high, format: :two),
    Stat.new(this: "expected_assists_per_90", last: "last_season_expected_assists_per_90",
             term: :expected_assists_per_90, better: :high, format: :two),

    Stat.new(this: "expected_goals_conceded_per_90", last: "last_season_expected_goals_conceded_per_90",
             term: :expected_goals_conceded_per_90, better: :low, format: :two, paid: :sheets),
    Stat.new(this: "saves_per_90", last: "last_season_saves_per_90",
             term: :saves_per_90, better: :high, format: :two, paid: :keeper),
    Stat.new(this: "defensive_contribution_per_90", last: "last_season_defensive_contribution_per_90",
             term: :defensive_contribution_per_90, better: :high, format: :two, paid: :defending),

    Stat.new(this: "season_bonus", last: "last_season_bonus", term: :bonus, better: :high, format: :whole)
  ].freeze

  def initialize(left:, right:)
    @left = Matchup::Side.wrap(left)
    @right = Matchup::Side.wrap(right)
  end

  def call
    rows = UNDERLYING.filter_map { |stat| row_for(stat) }
    return [] if rows.empty?

    [ Group.new(title: "Underlying numbers", rows: rows) ]
  end

  private

  attr_reader :left, :right

  def row_for(stat)
    key = season_started? ? stat.this : stat.last
    return if key.nil? || !paid_for?(stat)

    side_readings = sides.map { |side| reading_for(side, key, stat) }
    present = side_readings.filter_map(&:value)
    return if present.empty? || present.all?(&:zero?)

    row_of(stat, *side_readings)
  end

  def row_of(stat, left_reading, right_reading)
    Row.new(term: StatGlossary.fetch(stat.term), leader: leader(stat, left_reading.value, right_reading.value),
            left: left_reading.text, right: right_reading.text,
            shares: shares(stat, left_reading.value, right_reading.value))
  end

  def shares(stat, *values)
    return if values.any?(&:nil?) || !values.max.positive?

    stat.better == :low ? shares_of_least(values) : shares_of_most(values)
  end

  def shares_of_most(values)
    values.map { |value| value.clamp(0..) / values.max.to_f }
  end

  def shares_of_least(values)
    values.map { |value| value.positive? ? values.min / value.to_f : 1.0 }
  end

  def sides = [ left, right ]

  def paid_for?(stat)
    sides.flat_map(&:players).any? { |player| ExpectedPoints.worth_showing?(stat.paid, player.position) }
  end

  def reading_for(side, key, stat)
    total_reading(side.players.map { |player| readings.dig(player.id, key) }, stat.format)
  end

  # A side is worth what everybody on it does between them, so the figures are summed.
  # A total is only a total when we have all of it: a side missing one man's figure is
  # left blank rather than reported as the rest of the side without him.
  def total_reading(values, format)
    total = values.sum if values.all?
    Reading.new(value: total, text: display(total, format))
  end

  # Which side the figure favours, where it favours anybody. Equal is nobody: lighting
  # both sides of a row says less than lighting neither.
  def leader(stat, left_value, right_value)
    return if left_value.nil? || right_value.nil? || left_value == right_value

    higher = left_value > right_value
    higher == (stat.better == :high) ? :left : :right
  end

  def display(value, style)
    return "—" if value.nil?

    case style
    when :whole then value.round.to_s
    when :one then format("%.1f", value)
    when :two then format("%.2f", value)
    end
  end

  def season_started?
    return @season_started unless @season_started.nil?

    @season_started = Gameweek.finished.any?
  end

  def readings
    @readings ||= Statistic.where(player_id: (left.players + right.players).map(&:id)).latest_by_player
  end
end
