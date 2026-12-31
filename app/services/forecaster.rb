# Works out and stores what every player is expected to score over a horizon, and
# ranks them by it. A subclass says which horizon: the coming gameweek, or the
# rest of the season.
#
# Forecasting used to happen while a page was being rendered, which meant the
# figure existed only for as long as somebody was looking at it. A forecast that
# is never written down cannot be checked afterwards, and a model nobody checks
# never improves. So this runs on the hour, stores the number, the rank and the
# working, and tags each one with the parameters that produced it.
#
# It writes only for a gameweek that has not started. Once the football begins the
# forecast is evidence, and evidence must not be quietly rewritten to match what
# happened.
class Forecaster < ApplicationService
  POSITIONS = %w[goalkeeper defender midfielder forward].freeze

  # FPL's word on whether a player is fit for the coming gameweek. See #fitness_of.
  FITNESS = "chance_of_playing".freeze

  # Not every change that moves the numbers is a tuned number. This one is the
  # reading rule: bump it whenever the same settings would now produce a different
  # forecast, so the new answers are filed apart from the old and a week's results
  # still trace back to what actually produced them.
  #
  # 2: a fitness flag is read from the gameweek being forecast and no earlier one.
  # 3: a club has one goalkeeper's place to share out, and being a bargain is a
  #    matter of degree measured in money rather than a bracket you are in or out of.
  # 4: what a player is paid for is read from what FPL actually pays. An assist is
  #    counted rather than expected, a clean sheet is the chance of one rather than
  #    the share he happened to keep, saves are paid in whole threes, and a full
  #    season of evidence stops being shrunk for doubt it has already answered.
  # 5: a season is a dial rather than a switch. What a player does is read from
  #    this season and last at once, weighted by how much of this one there is,
  #    instead of swapping wholesale at the first whistle and distrusting what
  #    replaced it. Last season's expected assists are read at all, having been
  #    mapped but never loaded.
  # 6: minutes multiply the answer rather than sitting inside our half of it, so
  #    the first of the three terms can be heard at all; and a thin minutes record
  #    may be lifted by what the game has paid to own him, discounted at the cheap
  #    end, rather than only where he has changed clubs. Last season's minutes are
  #    remembered and fade over a month rather than being blended in, a role being
  #    the one thing a summer changes.
  # 7: a recent run is read against what a player scored last season rather than
  #    against this season's average, which early on is the same thirty days as
  #    the run itself and divided to exactly one for everybody. The run is read
  #    against the field rather than in the absolute, a short window sitting below
  #    a season average for almost everybody, and how far it may swing a player
  #    opens as the window fills rather than being a fifth from the first week. A
  #    signing's new-club cap falls on the minutes he played elsewhere and not on
  #    the ones he has played here.
  # 11: a week missed through a ban is not a week out of the side, in his minutes or
  #    in his form; a recent run says half as much; and last season is believed for
  #    ten matches rather than five.
  # 12: over the longer horizons, a regular back from a spell out works his way back
  #    to the minutes he played before it, as far as his ownership vouches for him.
  # 13: over the longer horizons, a week's transfers fade with each game further ahead
  #    rather than counting in full until the last of them.
  MODEL = 13

  RECENT_GAMEWEEKS = 3

  # What FPL reads a player's form over.
  FORM_WINDOW = 30.days

  def initialize(gameweek: nil)
    @gameweek = gameweek || Gameweek.next_gameweek
  end

  def call
    return log_nothing_to_forecast unless forecastable?
    return keep_forecast_made_before_deadline if deadline_passed?

    rows = POSITIONS.flat_map { |position| rows_for(position) }
    return log_nothing_to_forecast if rows.empty?

    store(rows)
    @refused ? false : rows.size
  rescue => e
    Rails.logger.error "#{self.class.name} failed: #{e.message}"
    false
  end

  private

  def store(rows)
    Forecast.upsert_all(rows, unique_by: %i[player_id gameweek_id horizon])
    Rails.logger.info "Forecast #{rows.size} players for gameweek #{@gameweek.fpl_id} (#{horizon})"
  end

  # Which horizon a stored forecast belongs to. The subclass answers.
  def horizon
    raise NotImplementedError
  end

  # The fixtures the forecast is made over. The subclass answers: one gameweek's,
  # or all that remain.
  def matches
    raise NotImplementedError
  end

  def forecastable?
    @gameweek.present? && !@gameweek.is_finished?
  end

  def deadline_passed?
    @gameweek.start_time.past?
  end

  def keep_forecast_made_before_deadline
    Rails.logger.info "Gameweek #{@gameweek.fpl_id} deadline has passed, keeping the #{horizon} forecast made before it."
    0
  end

  def rows_for(position)
    players = Player.where(position: position).where.not(team_id: nil).to_a
    return [] if players.empty?

    forecasts = expected_points_for(players)
    return refuse(position, players, forecasts) unless anybody_scores?(forecasts)

    rank_rows(players, forecasts)
  end

  def anybody_scores?(forecasts)
    forecasts.any? { |_, forecast| forecast[:points].to_f.positive? }
  end

  def rank_rows(players, forecasts)
    ordered(players, forecasts).each_with_index.map do |player, index|
      row_for(player, forecasts[player.id], index + 1)
    end
  end

  # A whole position scoring nothing is not a forecast, it is a missing input:
  # every player is multiplied by his minutes, his fixtures and his fitness, so
  # one of those being absent takes the lot to nought.
  #
  # Writing that would replace last week's honest numbers with a wall of noughts
  # and empty the page, which is how this last went wrong: three runs reported
  # success while the site showed nothing. So refuse, keep whatever is already
  # stored, and say which input is missing.
  def refuse(position, players, forecasts)
    Rails.logger.error(
      "Refusing to write #{position} forecasts for gameweek #{@gameweek.fpl_id}: " \
      "nobody could be scored. #{missing_inputs(players, forecasts)}"
    )
    @refused = true
    []
  end

  # Which of the three things a forecast is multiplied from was missing.
  INPUTS = {
    "with minutes on record" => ->(w) { w[:minutes].to_i.positive? },
    "with a fixture" => ->(w) { w[:games].to_f.positive? },
    "we could measure" => ->(w) { w[:ours].present? }
  }.freeze

  def missing_inputs(players, forecasts)
    working = forecasts.values.filter_map { |forecast| forecast[:working].presence }
    tally = INPUTS.map { |label, test| "#{working.count(&test)} #{label}" }
    "#{players.size} players, #{tally.join(', ')}"
  end

  # Most points first, with players we cannot forecast at the bottom: unknown is
  # not the same as good.
  def ordered(players, forecasts)
    players.sort_by do |player|
      points = forecasts.dig(player.id, :points)
      [ points ? 0 : 1, -(points || 0), player.short_name.to_s ]
    end
  end

  def expected_points_for(players)
    ExpectedPoints.call(players.map { |player| ranking_for(player) }, **inputs_for(players))
  end

  def inputs_for(players)
    {
      stats: stats_for(players),
      fixtures_by_team: fixtures_by_team,
      season_started: gameweeks_played.positive?,
      gameweeks_played: gameweeks_played,
      managers: total_managers,
      movers: movers,
      fitness: fitness(players),
      comebacks: comebacks(players)
    }.merge(model_overrides)
  end

  # How fit a player is over this horizon. For one week FPL's own flag answers it,
  # so nothing is passed and the model reads the flag. A horizon long enough for
  # an injury to heal has to ask a different question, and its subclass says so.
  def fitness(_players)
    {}
  end

  # Who is working his way back from a spell out. Nobody, for one week: what he is
  # playing now answers that. A longer horizon has time for him to get there.
  def comebacks(_players)
    {}
  end

  # How this horizon departs from the default model. The weekly forecast takes it
  # as it comes; a subclass may turn a knob down. Kept in the strategy tag too, so
  # a stored forecast still says which settings produced it.
  def model_overrides
    {}
  end

  # Asked once for the run rather than once per position: the same four positions
  # were putting the same question to the database four times over.
  def gameweeks_played
    @gameweeks_played ||= Gameweek.finished.count
  end

  def ranking_for(player)
    ConsensusRanking::Ranking.new(player_id: player.id, position: player.position, team_id: player.team_id)
  end

  def row_for(player, forecast, rank)
    now = Time.current
    { player_id: player.id, gameweek_id: @gameweek.id, strategy_id: strategy.id, horizon: horizon,
      rank: rank, score: forecast&.dig(:points), working: forecast&.dig(:working) || {},
      created_at: now, updated_at: now }
  end

  # A player's record as it stood by this gameweek, latest reading first claim.
  #
  # Live this changes nothing, because a forecast for the coming week is made
  # before any later week has a reading to give. It matters when the week is
  # re-run: marking one set of settings against another means making the same
  # forecast twice from the same evidence, and evidence gathered after the
  # football is not evidence, it is hindsight. Left unscoped, a settings change
  # tried in November would be handed November's form to forecast August with,
  # and would beat the settings that had to guess. Every time.
  def stats_for(players)
    stats = record_of(players)
    fitness_of(players).each { |player_id, reading| stats[player_id].merge!(reading) }
    read_around_bans(stats, players)
  end

  # A week he was banned for is not a week he was left out, so his recent minutes
  # and his form are both read over the weeks he was free to play.
  def read_around_bans(stats, players)
    bans = Suspensions.before(@gameweek, players)
    recent_minutes(players, bans).each { |player_id, share| stats[player_id][ExpectedPoints::RECENT_MINUTES] = share }
    bans.each { |player_id, weeks| stats[player_id].merge!(excused(stats[player_id], weeks)) }
    stats
  end

  # The share of the last few gameweeks' football he played, reaching further back
  # to make up the number where he was banned for any of them.
  def recent_minutes(players, bans)
    free = players.to_h { |player| [ player.id, recent_gameweeks_without(bans[player.id]) ] }.compact_blank
    played = minutes_in(free.values.flatten.uniq, free.keys)
    free.to_h { |player_id, weeks| [ player_id, share_of_football(played.values_at(*[ player_id ].product(weeks))) ] }
  end

  def share_of_football(minutes)
    minutes.sum(&:to_f) / (minutes.size * ExpectedPoints::FULL_MATCH)
  end

  def minutes_in(gameweek_ids, player_ids)
    Statistic.where(player_id: player_ids, type: "minutes", gameweek_id: gameweek_ids)
             .group(:player_id, :gameweek_id).sum(:value)
  end

  def recent_gameweeks
    finished_weeks.select { |week, _| week >= @gameweek.fpl_id - RECENT_GAMEWEEKS }.values
  end

  def recent_gameweeks_without(banned)
    finished_weeks.except(*banned).values.last(recent_gameweeks.size)
  end

  # => { fpl_id => id }, oldest first.
  def finished_weeks
    @finished_weeks ||= finished_before.order(:fpl_id).pluck(:fpl_id, :id).to_h
  end

  def finished_before
    Gameweek.finished.where(fpl_id: ...@gameweek.fpl_id)
  end

  # What a ban did to his record, undone. FPL's form is points per match over
  # thirty days and counts the matches he was banned for as noughts, so it is
  # shared out again over the ones he could have played.
  def excused(stats, banned)
    excuse = { ExpectedPoints::WEEKS_BANNED => banned.size.to_f }
    free = (form_weeks - banned).size
    return excuse if stats["form"].nil? || free.zero?

    excuse.merge("form" => stats["form"] * form_weeks.size / free)
  end

  def form_weeks
    @form_weeks ||= finished_before.where(start_time: (@gameweek.start_time - FORM_WINDOW)..).pluck(:fpl_id)
  end

  def record_of(players)
    Statistic.where(player_id: players.map(&:id), type: ExpectedPoints::STAT_TYPES - [ FITNESS ])
             .where(gameweek_id: ..@gameweek.id)
             .latest_by_player
  end

  # A fitness flag is the one reading that must not be carried forward. It says
  # whether a player can play one particular Saturday, and FPL clears it by
  # publishing nothing at all once he is well again. Read as his latest word on
  # the matter, a doubt raised in September is still taking a quarter off him in
  # April, and a nought still has him ruled out of a game he started months ago.
  def fitness_of(players)
    Statistic.where(player_id: players.map(&:id), type: FITNESS, gameweek_id: @gameweek.id)
             .latest_by_player
  end

  def fixtures_by_team
    @fixtures_by_team ||= matches.each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |match, fixtures|
      add_fixture(fixtures, match, match.home_team_id, match.away_team, home: true)
      add_fixture(fixtures, match, match.away_team_id, match.home_team, home: false)
    end
  end

  def opponent_form
    @opponent_form ||= OpponentForm.before(@gameweek)
  end

  # A fixture FPL has not rated is still a fixture. Dropping it would turn a gap in
  # the data into a statement that the team is not playing, which multiplies every
  # player at that club down to nothing.
  def add_fixture(fixtures, match, team_id, opponent, home:)
    difficulty = match.difficulty_for(team_id)
    fixtures[team_id] << { difficulty: difficulty, opponent: opponent&.name, home: home }
                         .merge(opponent_form.ratings(opponent&.id, difficulty))
  end

  # Players who arrived over the summer, whose minutes record belongs to a
  # different club's team sheet. FPL publishes the date they signed.
  def movers
    @movers ||= Player.where(team_join_date: (@gameweek.start_time.to_date - 120)..).pluck(:id)
  end

  # FPL only publishes a manager count once a gameweek has been ranked, so this is
  # nought all summer and the transfer signal simply stays quiet.
  def total_managers
    @total_managers ||= Payload.events.maximum(Arel.sql("(data->>'ranked_count')::bigint")).to_i
  end

  # The parameters this forecast was made with, matched on the settings themselves
  # rather than on a single row that quietly goes stale. Change a constant and the
  # next run records a new set, while forecasts already made keep pointing at the
  # settings that actually produced them. Without that, a week's results are traced
  # back to whatever the code happens to say today, which is worse than useless
  # when the whole point is to find out which settings were better.
  def strategy
    @strategy ||= Strategy.find_or_create_by!(strategy_config: settings)
  end

  def settings
    ExpectedPoints.parameters.merge(model_overrides).merge(model: MODEL)
  end

  def log_nothing_to_forecast
    Rails.logger.info "No gameweek to forecast."
    false
  end
end
