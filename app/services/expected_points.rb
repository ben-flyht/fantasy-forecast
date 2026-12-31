# What we expect each player to score in the coming gameweek, in points.
#
# One number, arrived at by multiplying the three things that decide a return:
#
#   minutes share  x  points per 90  x  the games ahead
#
# They multiply because they multiply in reality. A brilliant player who does not
# start scores nothing, and that falls out of the arithmetic rather than needing a
# weight to say so. A team playing twice gets two goes; a team not playing gets
# none. The answer is in real points, so it can be compared across positions and,
# unlike a score out of a hundred, checked against what actually happened.
#
# Inputs are passed in so the service stays pure and quick to test:
#   rankings         - ConsensusRanking::Ranking (player_id, position, team_id)
#   stats            - { player_id => { stat_type => Float } }
#   fixtures_by_team - { team_id => [{ difficulty:, opponent:, home: }] } this week's games
class ExpectedPoints < ApplicationService
  # What the forecast reads. Every one of these reaches an answer: a figure that
  # is loaded and then multiplied by nothing costs a query and an illusion that
  # the model is weighing something it is not.
  #
  # Expected goal involvements and the clean sheet rate used to be here. They went
  # quiet when creating was priced from expected assists instead of the combined
  # figure, and when a clean sheet became the chance of one rather than the share
  # a side happened to keep. Both are still synced and still read by the
  # player page's record; they are simply no longer read here.
  #
  # The comparison page shows these and nothing else. See ComparisonStats.
  STAT_TYPES = %w[
    season_minutes last_season_minutes chance_of_playing
    expected_goals_per_90 saves_per_90
    expected_goals_conceded_per_90 defensive_contribution_per_90
    selected_by_percent transfers_in transfers_out now_cost form points_per_game season_bonus
    last_season_points
    expected_assists_per_90
    last_season_expected_assists_per_90
    last_season_expected_goals_per_90 last_season_saves_per_90 last_season_bonus
    last_season_expected_goals_conceded_per_90 last_season_defensive_contribution_per_90
  ].freeze

  # Which figure is the same measurement taken last season.
  #
  # All of these describe the same football, so a figure and its pair have to be
  # read together. Take a player's minutes from last season and his scoring rate
  # from a season he spent outside the league and he is credited with a full
  # campaign of turning up and doing nothing, which is how a promoted club's
  # defender came to outrank the man half the game had picked ahead of him.
  #
  # This was once a switch: last season until the first whistle, this season from
  # then on. It is now the far side of a blend. See #record.
  LAST_SEASON = {
    "season_minutes" => "last_season_minutes",
    "season_bonus" => "last_season_bonus",
    "expected_assists_per_90" => "last_season_expected_assists_per_90",
    "expected_goals_per_90" => "last_season_expected_goals_per_90",
    "saves_per_90" => "last_season_saves_per_90",
    "expected_goals_conceded_per_90" => "last_season_expected_goals_conceded_per_90",
    "defensive_contribution_per_90" => "last_season_defensive_contribution_per_90"
  }.freeze

  FULL_MATCH = 90.0
  FULLY_AVAILABLE = 100.0
  GAMEWEEKS_IN_SEASON = 38

  # Play seven minutes in ten of your side's football and you are a regular, which
  # is all this needs to establish. Past that the differences are availability luck
  # rather than role, and whether the luck is still running is the fitness flag's
  # business.
  REGULAR_SHARE = 0.7

  # Five matches of doubt, carried until the minutes outgrow it, so a rate built
  # from one lucky cameo cannot top the table.
  UNPROVEN_MINUTES = 450.0

  # Ten matches of this season before it says as much as last season does about how
  # good a player is.
  #
  # This was the five matches above, and five is too quick. A rate that has held
  # for a whole campaign is a better guess at the next month than one built since
  # September, so a cold spell was talking over twenty goals. See #settled.
  SETTLING_MINUTES = 900.0

  # A regular's season, which is what a record has to reach before the doubt lifts
  # from it entirely. A fixed quantity of football rather than however much has
  # been played so far. See #credibility.
  PROVEN_MINUTES = GAMEWEEKS_IN_SEASON * FULL_MATCH * REGULAR_SHARE

  # A player who has just changed clubs has a minutes record belonging to somebody
  # else's team sheet. Three thousand minutes at Newcastle says nothing about
  # whether he is first choice at Tottenham, so his record is allowed to argue for
  # half a match and no more until he has played some football for the new side.
  #
  # That caution is right for the coming week and too harsh for the rest of the
  # season, by when an established signing will long since have settled in. A
  # rest-of-season horizon lifts the cap so his record does more of the talking.
  NEW_CLUB_MINUTES = 0.5

  # How much of the game has to own a player before we take it that he is in the
  # side.
  #
  # A thin minutes record is an admission that we do not know whether he starts,
  # and that is the one question the crowd answers better than any record can:
  # managers do not spend a squad place on a man who sits out. So where a record
  # cannot say whether he is first choice, their money is allowed to.
  #
  # This once applied to new signings alone, on the grounds that a signing is the
  # only player we have confessed to guessing about. Giving minutes their real
  # force widened that confession to anyone whose record is thin, whatever thinned
  # it. Isak had 784 minutes behind him, a ninth of the game holding him at nine
  # million, and a record that could only argue he plays four tenths of a match:
  # the money knew he was first choice and had no way of saying so, and he fell
  # from fourth in his position to twenty-second.
  #
  # It stays the narrowest use we can make of ownership. It can only lift a player
  # and never mark him down, so a full record is left entirely alone. It stops at
  # a regular's share: backing may establish that a man plays, never that he is any
  # good, which is what his record is for. And it is discounted at the cheap end,
  # where owning a player is half a decision because somebody had to fill the slot
  # and the game piles into whichever cheap man is nailed on. That discount is what
  # separates the two players this is meant to tell apart: Isak at nine million,
  # lifted, from Kusi-Asare at four and a half with no minutes at all, who is not.
  # See CHEAP_BAND.
  #
  # A tenth of the game is a lot of managers when the average player is owned by
  # two per cent of it. A starting figure, to be settled by what actually happens
  # to these players' minutes.
  NAILED_ON = 10.0

  # How many matches a regular takes to work back up to his old minutes after a
  # spell out. Players a tenth of the game or more hold average 57 minutes in
  # their first match back and about 70 from the second. See #working_back.
  MATCHES_TO_RETURN = 3

  # FPL's scoring table, by position.
  GOAL = { "goalkeeper" => 10, "defender" => 6, "midfielder" => 5, "forward" => 4 }.freeze
  CLEAN_SHEET = { "goalkeeper" => 4, "defender" => 4, "midfielder" => 1, "forward" => 0 }.freeze

  # The other side of a clean sheet, and a separate rule rather than the same one
  # read backwards: a keeper or defender loses a point for every second goal his
  # side concedes, whether or not the sheet was ever going to be clean. Nobody
  # further up the pitch pays for them.
  CONCEDED = { "goalkeeper" => 1, "defender" => 1, "midfielder" => 0, "forward" => 0 }.freeze

  # The other half of the scoring table, and the only part of it that is not paid
  # by the goal: two points for clearing a bar of defensive actions in a single
  # match, ten of them at the back and twelve further up, where a player has to
  # win the ball back rather than merely be near it. Goalkeepers are not paid for
  # it at all.
  DEFENSIVE_POINTS = 2.0
  DEFENSIVE_ACTIONS = { "defender" => 10, "midfielder" => 12, "forward" => 12 }.freeze

  # How many players a club needs before its own figure is worth more than what
  # we would otherwise assume of it. See #club_rates.
  CLUB_EVIDENCE = 3

  ASSIST = 3

  # What FPL awards against what an expected assist measures.
  #
  # An expected assist is the chance the pass created. FPL also pays the man who
  # won the penalty, the man whose cross went in off a defender, and the man whose
  # saved shot fell to a team-mate. None of that is in the expected figure, and
  # last season the league was awarded 738 assists against 542 expected.
  #
  # Read per position because the gap is not one thing. A forward is paid more
  # than twice his expected figure, being the man fouled for the penalty and the
  # man whose rebound somebody else tucks away; further back it is about a third
  # again. Measured on last season's league totals.
  #
  # Calibrated on the league and not on the player, deliberately. Read a man's own
  # assists straight and the model buys whoever happened to have a freakish season:
  # Bruno Fernandes was credited with 24 against an expected 12, and taking that at
  # face value made him the best midfielder in the game by a margin he has never
  # actually held. The league ratio corrects what the expected figure does not
  # count without banking what one player got lucky on.
  ASSIST_AWARDED = { "goalkeeper" => 1.3, "defender" => 1.3,
                     "midfielder" => 1.3, "forward" => 2.25 }.freeze

  # Saves to the point, counted rather than divided by. See #save_points.
  SAVES_PER_POINT = 3

  # Where to stop asking. Twenty-four saves in a match is past anything on record,
  # and the terms beyond it are worth nothing to any total.
  MOST_SAVE_POINTS = 8

  # Two points for turning up and playing the hour, which almost every starter
  # does. It is the same for everyone, so it cannot separate two players who both
  # start, but it is most of what a forecast owes a reader: without it the numbers
  # are points above a baseline nobody sees rather than points.
  APPEARANCE = 2.0

  # How he has been scoring lately against how he scores normally, worth up to a
  # tenth either way. FPL's form is points per game over the last thirty days and
  # points_per_game is the same measure across the campaign, so the two divide
  # cleanly and the answer is "above or below his usual level".
  #
  # A tenth because form over four games is a loud, unreliable signal: enough to
  # separate a player in the middle of a run from one who has gone quiet, not
  # enough to make one haul outrank a season of evidence. It was a fifth, and
  # halving it brought forecasts closer to what happened in all three seasons it
  # was tried on. See ACCURACY.md.
  #
  # A tenth at the start, and more as the season goes on. In August the only
  # evidence is last year's, and a summer's form cannot be allowed to talk over a
  # whole campaign of it. By the spring the running is the evidence, last season
  # is the memory, and the swing has widened to let what is happening now say more
  # than what happened before. See #form_swing.
  FORM_SWING = 0.1
  FORM_SWING_GROWTH = 0.15

  # How many matches FPL's thirty-day form window holds once it is full, which is
  # the four games the swing above was chosen for. Before it is full it holds
  # fewer, and is trusted for less. See #window_filled.
  FORM_WINDOW = 4.0

  # How much the opponent matters, which depends entirely on what a player is
  # paid for.
  #
  # This used to be one number applied to the whole score, and that was wrong
  # three ways at once. Two points for turning up are the same against Arsenal as
  # against a promoted side, and no opponent can touch them. A clean sheet is the
  # opposite: who you are playing decides almost all of it, and the rate varies
  # about threefold between the kindest fixture in the game and the cruellest. A
  # goalkeeper's saves run the other way entirely, because a hard afternoon is a
  # busy one, and marking his saves down for a tough fixture had us paying him
  # least exactly when he had most to do.
  #
  # So the fixture is applied where the opponent has a say, in proportion to how
  # much say he has, and nowhere else. Difficulty runs one to five about a middle
  # of three, so the half-range below turns that into a number from minus one for
  # the worst fixture to plus one for the best.
  # Each step of difficulty multiplies rather than adds, because that is how the
  # real rates behave: a clean sheet is not a fixed number of percentage points
  # harder against each better side, it is a fraction as likely.
  AVERAGE_DIFFICULTY = 3

  # Clean sheets swing hardest, and the fixture is given a decisive say in them.
  # A step of three-quarters per grade opens a wide gap between the kindest
  # afternoon and the cruellest, wider than the raw historical rates on their own,
  # so an easy game and a very hard one are told firmly apart rather than nudged.
  CLEAN_SHEET_STEP = 1.75

  # Goals and assists move less than clean sheets, but are no longer treated as
  # near fixture-proof. A good forward still scores against good sides, yet a kind
  # fixture is now allowed to lift him and a cruel one to weigh on him by a margin
  # a reader can feel.
  ATTACK_STEP = 1.4

  # Saves run the other way: the afternoon that denies a goalkeeper his clean
  # sheet is the afternoon that keeps him busy.
  #
  # How much busier is the whole question, and it was answered far too generously.
  # At 0.62 the cruellest fixture in the game handed a keeper two and a half times
  # his usual saves, which no goalkeeper has ever managed: the best sides take
  # something like a third more shots than an ordinary opponent, not twice as
  # many. The arithmetic then said the same thing every week, because three saves
  # are worth one point and a clean sheet is worth four: a Bournemouth keeper away
  # at Man City was the second best pick in the game, ahead of every keeper with
  # an easy afternoon, purely for the shots he was going to face.
  #
  # So the step is back where the shot counts put it. A hard fixture still costs a
  # keeper less than it costs his defenders, which is the true part of the idea,
  # and it is still a cost.
  SAVE_STEP = 0.87

  # Goals conceded run with the opponent rather than against him, so this sits
  # below one like the saves it comes with. A step of a quarter puts about half
  # again as many goals past a side facing the champions as facing an ordinary
  # team, which is roughly what the goal records show. It is deliberately gentler
  # than the clean sheet step: whether a sheet stays clean at all turns on the
  # opponent far more than how many goals eventually go past.
  CONCEDE_STEP = 0.8

  # Defending runs with the opponent, like a goalkeeper's saves: the better the
  # side in front of you, the more there is to do. Gently, though, because how
  # much a team defends is mostly a matter of how it plays rather than who it is
  # playing, and the tables bear that out: the busiest defensive sides in the
  # league are mid-table, not the worst in it.
  DEFENSIVE_STEP = 0.9

  # What the crowd is willing to pay for him, and how far we let that speak.
  #
  # Ownership alone counts heads, and in a game with a hundred million to spend,
  # some of those heads are counting pennies: a cheap defender is owned partly
  # because somebody had to fill the slot. Ownership times price is what a manager
  # actually gave up to hold him, which deflates the enabler and rewards the
  # costly vote. It is not a perfect correction and nothing analytic is: strip
  # price out entirely and all that is left is "over-owned for how cheap he is",
  # which is the enabler signal again.
  #
  # The crowd is then treated as a forecast in its own right rather than as a
  # nudge to ours. Millions of managers, each choosing under a budget, produce an
  # ordering, and that ordering knows things a record cannot: who is fit, who has
  # a new role, who the manager talked up on Friday. So we take their order, read
  # off what a player at that rank is typically worth, and blend it with our own
  # answer.
  #
  # How much of the verdict the crowd gets is decided by what their vote cost
  # them. Owning a fifteen million pound striker is a decision a manager has had
  # to fund from the rest of his side, so it is worth listening to; owning a four
  # million pound defender is half a decision, because somebody had to fill the
  # slot. So the dearer the player, the more of the answer the crowd is given, and
  # the necessity at the cheap end is discounted rather than argued with.
  #
  # Choosing to spend good money on one player rather than another is a great deal
  # of ranking power, and before a ball is kicked it is the best forecast there
  # is. A price is FPL's own valuation, set by people who watch these players for
  # a living and updated every day the game is open; it remembers the season an
  # injured man had before he was hurt, which his own thin record has forgotten.
  # So the order the money makes leads, and a record is only allowed to nudge it.
  #
  # Costliness grows faster than price does. A hundred million buys one fifteen
  # million pound striker or three five million pound ones, so paying up is not
  # twice the decision at twice the price, it is more. Raising it to two and a half
  # lifts the player the crowd has dug deep for well clear of the cheap pick half
  # of them own because somebody had to fill the slot: it takes the dear-and-owned
  # over the cheap-and-owned, and leaves the dear-and-unowned where his lack of
  # backing puts him, which is how a man nobody starts stays down.
  #
  # It fades as the season runs. A price is a forecast, and a forecast is at its
  # best when it is all there is; once results are in they re-price the game
  # slower than the pitch does, so what a player is now doing is trusted over what
  # he cost. See #price_power.
  PRICE_POWER = 2.5
  PRICE_POWER_FLOOR = 1.5

  # How far a record may pull a player off the order his price and backing make.
  #
  # The market leads and the record nudges: a twentieth either way at the start,
  # so a thin or a flattering season can shade a player up or down without
  # overturning what he cost. Anyone the game has funded and picked keeps his
  # standing; his own numbers adjust it, they do not decide it. This is what stops
  # a healthy, cheap enabler's record vaulting an expensive man the crowd is
  # certain of but the record has barely seen.
  #
  # The band widens through the season, because a record earns the right to argue
  # as it grows. In August it is last year's and holds no surprises the price has
  # not already priced; by the spring it is the surest thing we have, and it is
  # let further off the market accordingly. See #nudge_width.
  CLAMP_WIDTH = 0.05
  PERF_GROWTH = 0.15

  # A club picks one goalkeeper. He plays the ninety minutes or he plays none, so
  # what his record says about his minutes is not a fraction of a match at all: it
  # is a chance of holding the one place his club has to give. Read that way, two
  # keepers at a club cannot both be first choice, and a deputy cannot be added to
  # the league as though his club had a second goal to defend.
  #
  # It matters because a keeper who might not start had no way of saying so. The
  # market leads the order and a record may nudge it by a few percent, so a Spurs
  # keeper with a third of a season behind him stood fourth in the game on the
  # strength of what a fifth of it had paid for him, and his own reading of two
  # thirds of a point a game was allowed to take three percent off that.
  #
  # Two signals say who holds the place, and they disagree in exactly the cases
  # worth getting right. The record says who has been playing, which is history
  # and can be a year out of date. The backing says who is about to, which is
  # live and knows about a summer signing or a manager's word on Friday. So the
  # crowd is heard in proportion to how much of it has spoken: a club whose
  # keepers a tenth of the game has bought between them is one the crowd has an
  # opinion about, and a club nobody owns is left to its record. The same
  # pseudo-count shape as #credibility, and the same tenth of the game as
  # NAILED_ON.
  KEEPER_BACKING = 10.0

  # How sharply a record separates a first choice from a deputy.
  #
  # Read flat, a keeper who played two and a half times another's minutes is two
  # and a half times as likely to start, which is not how a team sheet works: at
  # that gap one of them is the goalkeeper and the other is the substitute. So the
  # claim is raised before it is weighed, the same trick and the same reason as
  # PRICE_POWER.
  #
  # Four because the answer stops moving there. Alisson holds 0.86 of Liverpool's
  # place at two, 0.91 at three, 0.93 at four and 0.94 at six, while the keepers
  # this is meant to mark down do not shift at any setting. Past four a summer
  # signing's record at his old club starts to read as certainty about his new one.
  RECORD_POWER = 4.0

  GOALKEEPER = "goalkeeper".freeze

  # How far above the floor of a position a player stops being a bargain.
  #
  # At the cheap end ownership stops being a verdict on quality. Everybody needs a
  # bench and somebody has to fill it, so a quarter of the game owning the cheapest
  # keeper is a budget decision rather than a claim that he is any good. It is
  # still a claim that he plays, which is why these players are read against each
  # other rather than ignored. See #crowd_estimate.
  #
  # Being a bargain is a matter of degree, though, and this used to be a yes or no
  # decided by a share of the field: the cheapest tenth of a position. That was
  # wrong twice. Prices bunch on the floor, so a tenth by rank was 32% of
  # goalkeepers and 47% of midfielders. And a share of a tied field is not a line,
  # it is a cliff somebody is always standing on: the ninety-two midfielders at
  # five million sat at 0.0996 of their position against a threshold of 0.1, so one
  # more player priced below them would have moved the lot at once. Repricing a
  # single unowned midfielder by a step shifted the whole midfield table by an
  # average of sixteen places, and one player by a hundred and twenty-two. FPL
  # reprices players every night, and a forecast that lurches on somebody else's
  # price is one that cannot be marked against what happens.
  #
  # So it is measured in money, where a pound is a pound however many players
  # happen to share it, and it fades rather than stopping. The cheapest man in a
  # position is a complete bargain, half a million above him is half a bargain, and
  # a million above him is not a bargain at all. A million is two price steps: past
  # that a pick is about the player rather than about the budget.
  CHEAP_BAND = 10.0

  # What this week's transfers say, measured against the people who actually own
  # him: a hundred thousand sales is nothing from two million owners and a rout
  # from six hundred thousand.
  #
  # Deliberately lopsided. Managers sell on news, and they get it before our data
  # does: a benching, a knock in training, a suspension nobody has filed yet. A
  # rush for the exit is close to a statement of fact, so it can halve a player on
  # the spot. Buying is speculation about what somebody might do, which is worth
  # far less, so it can only ever add a little.
  EXODUS_FLOOR = 0.5
  INFLOW_CEILING = 1.15

  # How much of that is left with each game further ahead, for buying and selling.
  # All of it unless a horizon says otherwise. See #faded.
  BUYING_KEPT = 1.0
  SELLING_KEPT = 1.0

  SCORING_CALIBRATION = 0.8

  RECENT_MINUTES = "recent_minutes_share".freeze

  # How many of this season's weeks he has sat out banned. See Suspensions.
  WEEKS_BANNED = "weeks_banned".freeze

  # The knobs, gathered so a stored forecast can say which settings produced it and
  # so the optimiser has something to search over. FPL's scoring table is not among
  # them: five points for a midfielder's goal is a rule, not a parameter.
  def self.parameters
    {
      regular_share: REGULAR_SHARE, unproven_minutes: UNPROVEN_MINUTES, settling_minutes: SETTLING_MINUTES,
      form_swing: FORM_SWING, form_swing_growth: FORM_SWING_GROWTH, matches_to_return: MATCHES_TO_RETURN,
      clean_sheet_step: CLEAN_SHEET_STEP, attack_step: ATTACK_STEP, save_step: SAVE_STEP,
      concede_step: CONCEDE_STEP, defensive_step: DEFENSIVE_STEP, club_evidence: CLUB_EVIDENCE,
      clamp_width: CLAMP_WIDTH, perf_growth: PERF_GROWTH, price_power: PRICE_POWER,
      price_power_floor: PRICE_POWER_FLOOR, new_club_minutes: NEW_CLUB_MINUTES, nailed_on: NAILED_ON,
      cheap_band: CHEAP_BAND, keeper_backing: KEEPER_BACKING, record_power: RECORD_POWER, buying_kept: BUYING_KEPT, selling_kept: SELLING_KEPT,
      exodus_floor: EXODUS_FLOOR, inflow_ceiling: INFLOW_CEILING, scoring_calibration: SCORING_CALIBRATION
    }
  end

  def self.worth_showing?(rule, position)
    case rule
    when :keeper then position == GOALKEEPER
    when :sheets then CLEAN_SHEET.fetch(position, 0).positive?
    when :defending then DEFENSIVE_ACTIONS.key?(position) && position != Player::POSITION_FORWARD
    else true
    end
  end

  def initialize(rankings, stats:, fixtures_by_team:, season_started: true, gameweeks_played: nil,
                 managers: nil, movers: [], fitness: {}, comebacks: {},
                 clamp_width: CLAMP_WIDTH, new_club_minutes: NEW_CLUB_MINUTES,
                 buying_kept: BUYING_KEPT, selling_kept: SELLING_KEPT)
    @rankings = rankings
    @stats = stats
    @fixtures_by_team = fixtures_by_team
    @season_started = season_started
    @fitness, @comebacks = fitness, comebacks
    @gameweeks_played = gameweeks_played.to_i
    @managers = managers.to_i
    @movers = movers.to_set
    @clamp_width, @new_club_minutes = clamp_width, new_club_minutes
    @buying_kept, @selling_kept = buying_kept, selling_kept
  end

  # How far into the season we are, nought before it starts and one at its end.
  # The dial the record earns its say on: how wide a record may argue, how much a
  # recent run counts, and how far a price still leads. See #nudge_width,
  # #form_swing and #price_power.
  def season_progress
    return 0.0 unless @season_started

    (@gameweeks_played / GAMEWEEKS_IN_SEASON.to_f).clamp(0.0, 1.0)
  end

  # A twentieth at the start, widening as a record grows into something worth
  # hearing over the price that leads it.
  def nudge_width
    @clamp_width + PERF_GROWTH * season_progress
  end

  # Two and a half at the start, easing back towards a plain squaring as results
  # come in and re-price the game themselves.
  def price_power
    PRICE_POWER - (PRICE_POWER - PRICE_POWER_FLOOR) * season_progress
  end

  # A tenth once there is a month of running to read, widening from there as the
  # running becomes the evidence, and narrow while the window is nearly empty.
  def form_swing
    (FORM_SWING + FORM_SWING_GROWTH * season_progress) * window_filled
  end

  # How much football the form window actually holds, from a quarter of it in the
  # opening week to all of it a month in.
  #
  # The full swing is the right figure for four games, which is what FORM_SWING was
  # chosen for and what a thirty-day window holds in mid-season. In August it
  # holds one match, and one match handed the whole of the swing is a far
  # louder signal than the one it was priced for. Haaland's quiet opening
  # afternoon and João Pedro's eleven points both pinned against the edge of the
  # band, so a single week of football pushed the two best forwards in the game as
  # far as it could in opposite directions.
  #
  # So the band opens as the window fills. It is the same argument as
  # UNPROVEN_MINUTES and #credibility, applied to a measurement whose window
  # happens to be counted in days rather than in minutes played.
  def window_filled
    (@gameweeks_played / FORM_WINDOW).clamp(0.0, 1.0)
  end

  # How much football there has been to measure against. Before the season starts
  # that is last season's full campaign, which is what the minutes are read from;
  # counting the nought gameweeks played so far would make a regular out of anybody
  # who managed an hour last year.
  def weeks_of_football
    return GAMEWEEKS_IN_SEASON unless @season_started

    [ @gameweeks_played, 1 ].max
  end

  # => { player_id => { points: Float or nil, working: [{ label:, detail: }] } }
  def call
    @rankings.each_with_object({}) do |ranking, result|
      result[ranking.player_id] = forecast(ranking)
    end
  end

  # What one fixture is worth to a player against an ordinary one, exposed so a
  # projection can weigh a run of upcoming games by the same fixture maths the
  # forecast itself uses. One means an average opponent; above one is kinder.
  def fixture_worth(ranking, fixture)
    worth_of(ranking, fixture)
  end

  private

  # Minutes multiply the answer the two estimates settle on, instead of sitting
  # inside one of them.
  #
  # They used to sit inside ours, and could not survive the journey out. The
  # crowd's estimate carries no minutes of its own, and a record is only let nudge
  # the crowd by a few percent, so at the second gameweek playing no football at
  # all cost a well-owned man five percent: Watkins was our thirteenth best
  # forward on an estimate of exactly nought, while McBurnie, who had played the
  # full ninety, stood twenty-first. The first of the three terms this model is
  # built on was the one term it could not hear.
  #
  # So both estimates now price the same thing, which is what a player is worth
  # per 90 on the pitch, and everything deciding whether he is on it to earn that
  # multiplies afterwards: how much of the match he plays, whether he is fit for
  # it, how many games are in front of him, and what this week's traffic says.
  def forecast(ranking)
    ours = our_estimate(ranking)
    theirs = crowd_estimate(ranking)
    return { points: nil, working: {} } if ours.nil? && theirs.nil?

    points = calibrated(blended(ranking, ours, theirs)) * played_share(ranking) *
             availability(ranking) * games_ahead(ranking) * transfer_factor(ranking)
    { points: points, working: working_for(ranking, ours, theirs) }
  end

  def calibrated(per_90)
    APPEARANCE + SCORING_CALIBRATION * (per_90 - APPEARANCE)
  end

  def calibration(ranking, ours, theirs)
    per_90 = blended(ranking, ours, theirs)
    return 1.0 unless per_90.positive?

    calibrated(per_90) / per_90
  end

  # What a player is worth per 90 minutes on the pitch, before the fixture and
  # before this week's news. Nil when there is no record to read at all, because
  # unknown must not be ranked as though we had measured it.
  #
  # No minutes in it, for anybody. What the crowd and the record disagree about is
  # how good he is; how much he plays is not a matter for either of them to argue
  # and is applied to the finished answer instead. See #forecast.
  def our_estimate(ranking)
    return nil if minutes_share(ranking).nil?

    points_per_90(ranking)
  end

  # What a player standing where he stands with the crowd is typically worth, read
  # off our own figures for the players he is judged against. Where we agree with
  # them this changes nothing; where we disagree, each pulls the other.
  #
  # Who he is judged against depends on how cheap he is, because ownership means
  # two different things at the two ends of a position. At the top it says a
  # manager thought him worth funding from the rest of his side. At the bottom it
  # mostly says he plays, because somebody has to fill the slot and the game piles
  # into whichever cheap player is nailed on.
  #
  # So he is read among his budget peers and among the whole position, and the two
  # answers are weighed by how much of a bargain he is. A man on the floor of his
  # position is judged entirely among the cheap, where the best that can be said of
  # him is that he is the best of them. A man a million above it is judged entirely
  # against the field. Between the two he is part of each, which is what stops a
  # cheap-but-not-cheapest starter being capped at an enabler's ceiling: half of
  # Shaw is measured against every defender in the game, and he is a Manchester
  # United starter, not somebody's bench filler. See CHEAP_BAND.
  def crowd_estimate(ranking)
    return nil if conviction(ranking).zero?

    cheap = cheapness(ranking)
    field = estimate_among([ ranking.position, :field ], ranking)
    return field if cheap.zero?

    budget = estimate_among([ ranking.position, :budget ], ranking)
    return field if budget.nil?
    return budget if field.nil?

    field * (1 - cheap) + budget * cheap
  end

  # What the players he is judged against are worth to the man standing where he
  # stands among them.
  def estimate_among(bracket, ranking)
    curve = crowd_curve(bracket)
    place = crowd_place(bracket, ranking.player_id)
    return nil if curve.empty? || place.nil?

    curve[[ place, curve.size - 1 ].min]
  end

  # How much of a bargain he is, from one at the floor of his position to nought a
  # band above it. See CHEAP_BAND.
  def cheapness(ranking)
    prices = position_prices(ranking.position)
    return 0.0 if prices.empty?

    (1 - (price(ranking) - prices.min) / CHEAP_BAND).clamp(0.0, 1.0)
  end

  # The market leads and the record nudges. What a player cost and how the game
  # has backed him set where he stands; his own numbers may then shade that up or
  # down, but only within a band, so a record cannot overturn the money. See
  # #nudge_width for the band and PRICE_POWER for why the money is trusted to lead.
  #
  # A player nobody can measure is left to the crowd; a player nobody owns is left
  # to us; and a player who cannot play is judged on his record alone, his backing
  # having collapsed on the same news that ruled him out. See #ruled_out?.
  def blended(ranking, ours, theirs)
    return theirs if ours.nil?
    return ours if theirs.nil?
    return ours if ruled_out?(ranking)

    theirs * nudge(ours, theirs)
  end

  # How far the record moves the market: the record over the market, held inside
  # the band. One means they agree; the band's edges are the most a record is let
  # say against what a player cost and how he is owned.
  def nudge(ours, theirs)
    return 1.0 if theirs.zero?

    (ours / theirs).clamp(1 - nudge_width, 1 + nudge_width)
  end

  # Who a player is measured against: everybody in his position, or everybody in
  # it the money says is a budget pick. See #crowd_estimate for which of the two
  # answers him, and how much.
  def in_bracket(bracket)
    position, who = bracket
    return in_position(position) if who == :field

    in_position(position).select { |other| cheapness(other).positive? }
  end

  # Whether FPL has said he cannot play the coming week.
  #
  # His ownership has collapsed because of that same news, so letting the crowd
  # speak charges him for the injury twice: once in his availability, and again
  # in an ordering that is only low because he is hurt. Saliba is our own third
  # or fourth best defender on the record, and a rest-of-season page had him
  # sixty-eighth, most of which was managers selling a man we had already marked
  # unfit.
  #
  # So on a player who cannot play, their money tells us nothing we have not
  # already counted, and his own record does the talking. What being out costs
  # him is then one honest number rather than two vague ones multiplied: see
  # Availability.
  #
  # It changes nothing in the weekly forecast, where being ruled out takes him to
  # nought whatever anybody thinks of him.
  def ruled_out?(ranking)
    optional_stat(ranking, "chance_of_playing")&.zero?
  end

  def position_prices(position)
    @position_prices ||= {}
    @position_prices[position] ||= in_position(position).map { |other| price(other) }.reject(&:zero?)
  end

  # The bracket's own figures, best first: the shape of what is on offer in it.
  def crowd_curve(bracket)
    @crowd_curve ||= {}
    @crowd_curve[bracket] ||= in_bracket(bracket).filter_map { |ranking| our_estimate(ranking) }.sort.reverse
  end

  # Everyone in the bracket, in the order the crowd has put its money. Players the
  # crowd has treated identically are separated by our own reading of them, so a
  # tie cannot hand somebody another player's standing by accident.
  def crowd_order(bracket)
    @crowd_order ||= {}
    @crowd_order[bracket] ||= in_bracket(bracket)
                              .sort_by { |ranking| [ -conviction(ranking), -our_estimate(ranking).to_f ] }
                              .map(&:player_id)
  end

  # Where in that order a player stands. Asked of every player in the bracket, so
  # kept as a lookup rather than a scan of the order for each of them.
  def crowd_place(bracket, player_id)
    @crowd_places ||= {}
    @crowd_places[bracket] ||= crowd_order(bracket).each_with_index.to_h
    @crowd_places[bracket][player_id]
  end

  def in_position(position)
    @in_position ||= @rankings.group_by(&:position)
    @in_position[position] || []
  end

  # THE FIRST TERM: how much of a match his record says he plays, as a share of 90.
  # Whether he is fit to play it at all is asked later, of the finished answer,
  # because a man who is out scores nothing however highly anyone rates him.
  #
  # Nil when there is no record at all: a promoted or newly signed player is
  # unknown rather than expected to do nothing, and unknown must not be ranked as
  # though we had measured it.
  def minutes_share(ranking)
    record = regular_share(ranking)
    return nil if record.nil?

    working_back(ranking, [ record, backed_share(ranking) ].max)
  end

  # What a man back from a spell out will play over the games ahead, building from
  # what he is playing now to what he played before it.
  #
  # Most of them never quite get there: they settle under an hour, short of
  # regulars who were never away. The ones the game has paid to hold do, so he is
  # given as much of the way back as their money vouches for.
  #
  # Only the longer horizons say who is on his way back. For the coming week alone
  # the minutes he is playing now are the better guide.
  def working_back(ranking, share)
    comeback = @comebacks[ranking.player_id]
    return share if comeback.nil? || comeback.share <= share || goalkeeper?(ranking)

    share + (comeback.share - share) * recovered(comeback, fixtures_for(ranking).size) * vouched_for(ranking)
  end

  # How far back he is, on average, over the games ahead.
  def recovered(comeback, games)
    return 0.0 if games.zero?

    (0...games).sum { |game| [ (comeback.matches + game) / MATCHES_TO_RETURN.to_f, 1.0 ].min } / games
  end

  # How much of a match his record says he plays: this season's answer, or last
  # season's while that is still worth remembering.
  #
  # Each season is read against its own denominator, because that is what each is
  # a share of: this season against the football there has actually been, last
  # season against a regular's campaign.
  #
  # They are not blended, though, and that is the one place a minutes share parts
  # company with every rate above it. A rate is a noisy measurement of something
  # that holds still, so a thin one is properly dragged towards a fuller one. A
  # share of minutes is a claim about a player's role, and a role is exactly the
  # thing a summer changes. Blended, Isak's full ninety minutes in the opening week
  # counted for a sixth of the answer and an injury-hit campaign for the rest, and
  # a fit first-choice striker was forecast to play two thirds of a match. So the
  # better of the two claims stands, and last season's fades. See #remembered.
  def regular_share(ranking)
    share = recorded_share(ranking)
    recent = optional_stat(ranking, RECENT_MINUTES)
    return share if share.nil? || recent.nil?

    (share + recent) / 2
  end

  def recorded_share(ranking)
    now = share_of(minutes_now(ranking), regular_minutes(ranking))
    before = new_club_cap(share_of(minutes_before(ranking), PROVEN_MINUTES), ranking)
    return now if before.nil?

    remembered_share = before * remembered
    now.nil? ? remembered_share : [ now, remembered_share ].max
  end

  # A signing's minutes at his old club were earned on somebody else's team
  # sheet, so they are held to half a match. What he has played at this one is
  # not held to anything: those minutes are the very evidence the cap is waiting
  # for.
  #
  # The cap used to fall on the finished record, which meant it fell on both, and
  # a signing who had walked straight into his new side was still held to a
  # figure that only made sense for the club he had left. Tzolis started for
  # Arsenal and played seventy-five minutes of it, and was forecast sixty-three:
  # his own answer, from this club, was capped by a doubt about a different one.
  def new_club_cap(before, ranking)
    return before if before.nil? || !@movers.include?(ranking.player_id)

    [ before, @new_club_minutes ].min
  end

  # How much last season's team sheet still counts for, from all of it before a
  # ball is kicked to none of it a month in.
  #
  # It has to fade on the football there has been rather than on the football he
  # has played, because the player it protects is the one who is not playing.
  # Weighed by his own minutes, a man who has been dropped never accumulates the
  # evidence that would retire last year's record, and it speaks for him all
  # season.
  #
  # Five matches, the same five UNPROVEN_MINUTES doubts a rate for: a month of
  # team sheets settles what a player's role is.
  def remembered
    (1 - @gameweeks_played / (UNPROVEN_MINUTES / FULL_MATCH)).clamp(0.0, 1.0)
  end

  # What those minutes are as a share of the season they were played in, or no
  # opinion where that season was never played.
  def share_of(minutes, season)
    return nil if minutes.nil?

    [ minutes / season, 1.0 ].min
  end

  # What the game's money says about whether he is in the side, discounted at the
  # cheap end where owning a man says less about him. See NAILED_ON.
  def backed_share(ranking)
    REGULAR_SHARE * vouched_for(ranking)
  end

  def vouched_for(ranking)
    (ownership(ranking) / NAILED_ON).clamp(0.0, 1.0) * (1 - cheapness(ranking))
  end

  # A goalkeeper's chance of being the one his club picks. See KEEPER_BACKING.
  def starting_share(ranking)
    club_shares(ranking.team_id)[ranking.player_id] || 0.0
  end

  def club_shares(team_id)
    @club_shares ||= {}
    @club_shares[team_id] ||= share_between(@rankings.select { |other| other.team_id == team_id })
  end

  # One place, split between the keepers who might hold it. The record says who
  # has been playing and the backing says who is about to, and where only one of
  # them has anything to say it says all of it: a promoted club has no record for
  # anybody, and a weighted average of a figure and nothing would leave its whole
  # goalmouth sharing a quarter of a place.
  def share_between(squad)
    record = claims(squad) { |ranking| minutes_share(ranking).to_f**RECORD_POWER }
    backing = claims(squad) { |ranking| conviction(ranking) }
    return record if backing.nil?
    return backing if record.nil?

    weighed(squad, record, backing, crowd_heard(squad))
  end

  def weighed(squad, record, backing, heard)
    squad.to_h do |ranking|
      [ ranking.player_id, record[ranking.player_id] * (1 - heard) + backing[ranking.player_id] * heard ]
    end
  end

  # Each man's claim as a share of every claim made, or nil where nobody has one.
  def claims(squad)
    made = squad.to_h { |ranking| [ ranking.player_id, yield(ranking) ] }
    total = made.values.sum
    return nil if total.zero?

    made.transform_values { |claim| claim / total }
  end

  # How much of the say the crowd gets at this club, which is how much of it has
  # spoken. See KEEPER_BACKING.
  def crowd_heard(squad)
    owned = squad.sum { |ranking| ownership(ranking) }
    owned / (owned + KEEPER_BACKING)
  end

  def goalkeeper?(ranking)
    ranking.position == GOALKEEPER
  end

  # How much of a match he is expected to be on the pitch for. A share of one for
  # an outfield player, and for a goalkeeper the chance he is the one his club
  # picks, that being the same question asked of a place which cannot be shared.
  def played_share(ranking)
    return starting_share(ranking) if goalkeeper?(ranking)

    minutes_share(ranking).to_f
  end

  # How much football we have watched him play, this season and last. Either may
  # be silent: a promoted player has no last season in this league, and nobody
  # has a this season until a ball is kicked.
  def minutes_now(ranking)
    optional_stat(ranking, "season_minutes")
  end

  def minutes_before(ranking)
    optional_stat(ranking, "last_season_minutes")
  end

  # How far this season has taken over from last, nought in August and most of
  # the way across by the time a record can stand on its own.
  #
  # Read against SETTLING_MINUTES the two seasons are level after ten full
  # matches.
  def settled(ranking)
    played = minutes_now(ranking).to_f
    played / (played + SETTLING_MINUTES)
  end

  # What he does, from both seasons at once, this season leading as it grows.
  #
  # This used to be a switch, and a switch is right twice a year and wrong for the
  # month after. At the second gameweek it threw away Haaland's three thousand
  # minutes in order to read the ninety that had replaced them, then shrank those
  # ninety by four fifths for being thin, and his per-90 fell from seven points to
  # under three. The two seasons did not even disagree: 0.78 expected goals a game
  # against 0.74. We were discarding the evidence that said the same thing as the
  # evidence we kept, and calling the remainder doubtful.
  #
  # So the two are blended, weighted by how much of this season there is to read.
  # Either side may be silent, and silence is no opinion rather than a nought: a
  # promoted player is read on this season alone, and an August on last.
  def record(ranking, type)
    blend(optional_stat(ranking, type), optional_stat(ranking, LAST_SEASON.fetch(type)),
          settled(ranking))
  end

  # Two readings of the same thing, weighed by how far this season has taken over
  # from last. Either may be silent, and a silence is no opinion rather than a
  # nought: what the other one says stands unaltered.
  def blend(now, before, settled)
    return before.to_f if now.nil?
    return now.to_f if before.nil?

    now * settled + before * (1 - settled)
  end

  # What a regular would have played of the football open to him, which leaves out
  # the weeks he was banned: nobody can be picked for those.
  def regular_minutes(ranking)
    weeks = [ weeks_of_football - stat(ranking, WEEKS_BANNED), 1 ].max
    weeks * FULL_MATCH * REGULAR_SHARE
  end

  # Whether he can play at all, which multiplies the finished answer.
  #
  # For the coming week that is FPL's fitness flag, and absent means fit: reading
  # a missing figure as a plain zero would mark every healthy player unavailable.
  # Over a longer horizon the question changes from "is he fit on Saturday" to
  # "how much of this is he fit for", and the caller answers it. See Availability.
  def availability(ranking)
    return @fitness[ranking.player_id] if @fitness.key?(ranking.player_id)

    (optional_stat(ranking, "chance_of_playing") || FULLY_AVAILABLE) / FULLY_AVAILABLE
  end

  # THE SECOND TERM: what he is worth per 90 minutes, from what he actually does
  # rather than what he happened to score, priced with FPL's own scoring table.
  # Appearance points are left out: everyone in a position gets the same two.
  # Against nobody in particular unless a fixture is named, which is how the
  # crowd's curve and a player's own standing are read: both are about what he is
  # worth on an ordinary afternoon.
  # A fixture is only ever read for how hard it is, so a player is worth the same
  # in any two matches of the same difficulty and is worked out once for each. Over
  # a season that is six answers a player rather than one per fixture, and it is
  # the whole of the saving in every rate underneath it.
  def points_per_90(ranking, fixture = nil)
    @points_per_90 ||= {}
    @points_per_90[[ ranking.player_id, fixture&.values_at(:difficulty, :attack, :defence) ]] ||=
      APPEARANCE + scoring_per_90(ranking, fixture)
  end

  # What he adds beyond turning up. Shrunk for a thin record and moved by his
  # recent run, neither of which should touch the appearance points: those are
  # certain the moment he is on the pitch.
  def scoring_per_90(ranking, fixture = nil)
    earned_against(ranking, fixture) * credibility(ranking) * form_factor(ranking)
  end

  # Each part of what he earns, moved by however much the opponent has to say
  # about that part. Bonus is left where it is: it is awarded for being among the
  # best three on the day, which is a comparison with the other twenty-one men on
  # the pitch rather than with the badge on their shirts.
  def earned_against(ranking, fixture)
    attacking_points(ranking) * swing(ATTACK_STEP, fixture) +
      clean_sheet_points(ranking) * swing(CLEAN_SHEET_STEP, fixture) +
      save_points(ranking) * swing(SAVE_STEP, fixture) +
      conceded_points(ranking, fixture) +
      defensive_points(ranking, fixture) +
      bonus_points(ranking)
  end

  def attacking_points(ranking)
    goal_points(ranking) + assist_points(ranking)
  end

  # How far one part of a score is moved by who he is playing. No fixture named
  # means no opinion, which leaves the figure as it stands.
  def swing(step, fixture)
    return 1.0 if fixture.nil?

    step**(AVERAGE_DIFFICULTY - difficulty_of(fixture, step == ATTACK_STEP ? :attack : :defence))
  end

  # Bonus is awarded per match to the three best performers, so it is not in any
  # per-90 rate FPL publishes and has to be worked out from his own totals.
  #
  # Dividing by the minutes he actually played would undo the doubt the rest of
  # the model carries: a rate that grows as the minutes shrink, multiplied by a
  # credibility that shrinks with them, cancels to a fixed share of his bonus
  # however little football it came from. So a short record is read against the
  # five matches of doubt instead, and one bonus point off the bench stays worth
  # about what it was.
  def bonus_points(ranking)
    blend(bonus_rate(ranking, "season_bonus", minutes_now(ranking)),
          bonus_rate(ranking, "last_season_bonus", minutes_before(ranking)),
          settled(ranking))
  end

  # One season's bonus as a rate per 90, so the two campaigns meet as rates and
  # not as totals. Forty-three bonus points off a full season and none off one
  # quiet afternoon are not two numbers that can be averaged.
  def bonus_rate(ranking, type, played)
    return nil if played.nil? || played.zero?

    stat(ranking, type) / ([ played, UNPROVEN_MINUTES ].max / FULL_MATCH)
  end

  # Nought before a ball is kicked, and nought for a player with no record, both of
  # which read as no opinion rather than as a slump.
  def form_factor(ranking)
    ratio = form_ratio(ranking)
    return 1.0 if ratio.nil?

    (ratio / typical_ratio).clamp(1 - form_swing, 1 + form_swing)
  end

  # How his recent run compares with his usual level. No opinion where either
  # figure is missing.
  def form_ratio(ranking)
    recent = stat(ranking, "form")
    usual = usual_scoring(ranking)
    return nil if recent.zero? || usual.zero?

    recent / usual
  end

  # The middle of that comparison across everybody he is ranked against.
  #
  # A short window sits below a season's average for almost everyone, because a
  # gameweek's scoring is a few hauls and a great many blanks: the middle
  # gameweek is worth less than the mean one. Read straight against a season
  # figure, one week of football marked four players in five out of form, the
  # median landed on the floor of the swing, and what was meant to be a
  # comparison became a flat deduction.
  #
  # So the ratio is read against the middle of the same ratio for his position,
  # which is what makes this a form signal rather than a statement about the
  # shape of the distribution. Being in form means scoring more than the players
  # around you are scoring, and that is now what it measures. It also needs no
  # unwinding later: as the season lengthens the window and the average converge,
  # the middle drifts to one on its own, and this stops doing anything.
  #
  # Calibrated on the field and not on the player, for the same reason as
  # ASSIST_AWARDED above.
  def typical_ratio
    return @typical_ratio if defined?(@typical_ratio)

    ratios = @rankings.filter_map { |other| form_ratio(other) }
    @typical_ratio = ratios.empty? ? 1.0 : middle_of(ratios)
  end

  # What he normally scores, which is the thing a recent run is read against.
  #
  # This used to be FPL's points_per_game, and for the first month of a season
  # that is not a baseline at all: points_per_game is this season's average and
  # form is the last thirty days, and early on they are the same football. They
  # divided to exactly one for all 292 players who had a record at the second
  # gameweek, so the swing above was multiplying by nothing for a month, in the
  # very window where a manager most wants to know who has started well.
  #
  # So the baseline is what he scored last season, which cannot move with the
  # numerator, and it fades across to this season's average as the campaign grows
  # long enough to be a different window from the form. See #remembered.
  #
  # Last season is read per 90 and FPL's form is per appearance, which are the
  # same number for a man who plays whole games and not for a substitute, whose
  # run therefore reads a little cool. The swing is a quarter either way at most, so
  # the mismatch cannot do much; measuring it properly needs last season's
  # appearances, which FPL does not publish on this endpoint.
  def usual_scoring(ranking)
    blend(optional_stat(ranking, "points_per_game"), last_season_per_90(ranking), 1 - remembered)
  end

  # What he scored last season, per 90 minutes on the pitch. No opinion where he
  # did not play it.
  def last_season_per_90(ranking)
    played = minutes_before(ranking)
    return nil if played.nil? || played.zero?

    stat(ranking, "last_season_points") / (played / FULL_MATCH)
  end

  def goal_points(ranking)
    GOAL.fetch(ranking.position, 4) * goals(ranking)
  end

  # What his creating is worth, priced at what the league is actually paid for it.
  #
  # Goals need no such correction and are still read from what was expected,
  # because over a season a man scores about what his chances were worth. The
  # difference is that goals are scored and assists are awarded, and FPL awards
  # them on a broader definition than the expected figure measures.
  #
  # See ASSIST_AWARDED for the size of that gap, why the correction is taken from
  # the league rather than from the player's own assists, and why it differs by
  # position.
  def assist_points(ranking)
    ASSIST * ASSIST_AWARDED.fetch(ranking.position, 1.3) *
      record(ranking, "expected_assists_per_90")
  end

  # A clean sheet is worth the chance of keeping one, which is not the same as the
  # share of his matches that happened to finish nought.
  #
  # Read from what a side actually kept, a defence that shut out more teams than
  # its football deserved banks the luck and carries it forward as though it were
  # a skill. Arsenal kept 0.59 a game against an expected 0.49, and that tenth of
  # a clean sheet, worth four points every time it lands, was most of what stood a
  # centre back above the best forward in the game. Across the league the two
  # figures agree to within a few per cent, which is exactly what luck looks like:
  # it cancels between clubs and it does not cancel inside one.
  #
  # So it is read from the goals a side is expected to concede, the same figure
  # #conceded_points already works from, and the two halves of a defence finally
  # answer to the same evidence. A sheet stays clean when nothing goes past, and
  # for goals arriving independently that is exp(-expected).
  # Nobody we cannot measure is credited with a shut-out. A side with no conceding
  # record reads as nought expected against, and nought expected against is a
  # certainty of keeping it, which would hand every unknown defence in the game the
  # best clean sheet rate there is. Silence is no opinion, not a perfect one.
  def clean_sheet_points(ranking)
    conceded = club_figure(ranking, "expected_goals_conceded_per_90",
                           if_promoted: :the_worst_in_the_league)
    return 0.0 unless conceded.positive?

    CLEAN_SHEET.fetch(ranking.position, 0) * Math.exp(-conceded)
  end

  # What the goals that go past him cost, which until now was nothing at all: a
  # keeper at a leaky club was charged for the clean sheets he would not keep and
  # given the goals themselves for free.
  #
  # This one takes the fixture itself rather than being multiplied by a swing
  # afterwards, because the points do not follow the goals in a straight line and
  # so cannot be scaled after the fact. See #pairs_of.
  def conceded_points(ranking, fixture)
    penalty = CONCEDED.fetch(ranking.position, 0)
    return 0.0 if penalty.zero?

    -penalty * pairs_of(goals_past_him(ranking, fixture))
  end

  def goals_past_him(ranking, fixture)
    conceded = club_figure(ranking, "expected_goals_conceded_per_90", if_promoted: :the_worst_in_the_league)
    conceded * swing(CONCEDE_STEP, fixture)
  end

  # What a club's players do, where the man himself has no record of doing it.
  #
  # His own figure first, and his club's where he has none: conceding and
  # defending are things a side does together, so a man signed from abroad takes
  # the rate of the defence he has joined rather than no rate at all.
  #
  # A promoted club has no record for anybody, and what to assume of them depends
  # entirely on the measurement. They concede more than anyone, so an unknown
  # defence is charged the worst we know of; left at nought it handed the sides
  # most likely to ship goals the only clean bill in the league. They do not,
  # however, defend any more than the rest. Sunderland and Leeds came up a year
  # ago and make 8.4 defensive actions a game against a league middle of 8.2,
  # while the top of that table is Everton and Newcastle, both long established.
  # So an unknown club is ordinary there, and reaching for the highest figure
  # because it worked for goals would hand players nobody has seen the best rate
  # in the league.
  def club_figure(ranking, type, if_promoted:)
    own = record(ranking, type)
    return own if own.positive?

    club_rates(type)[ranking.team_id] || unknown_club(type, if_promoted)
  end

  # What each club does, taken as the middle of its players' figures so that one
  # man who played only the afternoons it went wrong cannot speak for the side.
  #
  # A club needs a few of them before its own figure beats the assumption. Ipswich
  # had exactly one defender with a conceded rate and the whole squad was
  # inheriting his, which is one man's record wearing a club's name.
  def club_rates(type)
    @club_rates ||= {}
    @club_rates[type] ||= @rankings.group_by(&:team_id).each_with_object({}) do |(team_id, members), rates|
      recorded = members.map { |member| record(member, type) }.select(&:positive?)
      rates[team_id] = middle_of(recorded) if recorded.size >= CLUB_EVIDENCE
    end
  end

  def unknown_club(type, assumption)
    figures = club_rates(type).values
    return 0.0 if figures.empty?

    assumption == :the_worst_in_the_league ? figures.max : middle_of(figures)
  end

  def middle_of(values)
    values.sort[values.size / 2]
  end

  # THE DEFENDING, which is not a rate however FPL publishes it.
  #
  # Two points for clearing a bar in a single match, so what matters is how often
  # he clears it rather than what he averages, and the two are nothing alike. A
  # defender averaging six actions clears ten in about one match in twelve; at
  # nine it is two in five; at eleven it is two in three. Multiplying the average
  # by anything at all prices those three the same way, which is why this is the
  # one part of the scoring table that cannot be read straight off a per-90 rate.
  #
  # Nor can a threshold be scaled by minutes afterwards, because half a match is
  # far less than half a chance of ten actions. So it is worked out over the
  # minutes he actually plays and then divided back out by them: everything here
  # is multiplied by his minutes later, and this way what survives that is the
  # figure calculated here.
  def defensive_points(ranking, fixture)
    bar = DEFENSIVE_ACTIONS[ranking.position]
    share = minutes_share(ranking).to_f
    return 0.0 if bar.nil? || !share.positive?

    actions = club_figure(ranking, "defensive_contribution_per_90", if_promoted: :an_ordinary_side)
    DEFENSIVE_POINTS * chance_of_clearing(actions * share * swing(DEFENSIVE_STEP, fixture), bar) / share
  end

  # How often a count averaging this much comes out at the bar or above, for
  # actions arriving independently through a match.
  def chance_of_clearing(expected, bar)
    return 0.0 unless expected.positive?

    term = Math.exp(-expected)
    below = term
    (1...bar).each do |count|
      term *= expected / count
      below += term
    end
    [ 1 - below, 0.0 ].max
  end

  # How many whole pairs of goals to expect, since only the second of each pair
  # costs anybody a point.
  #
  # Half the goals is the obvious answer and the wrong one, because the lone goal
  # in a one-nil defeat is free and half the time a side conceding two ships them
  # in separate matches. Goals arrive at random and independently, and for
  # arrivals like that the pairs come out as the goals themselves less the chance
  # there is an odd one left over. On a side shipping one and a half a game the
  # difference is a third of a point every week, all of it charged to the clubs
  # that concede most.
  def pairs_of(goals)
    return 0.0 unless goals.positive?

    (goals - (1 - Math.exp(-2 * goals)) / 2) / 2
  end

  # Only ever anything for a keeper, so this needs no position of its own.
  #
  # A point for every third save, which is a threshold and not a rate. FPL counts
  # the saves in a match, pays for each whole three of them, and throws the
  # remainder away at full time: five saves are one point, not one and two
  # thirds. Divided straight through, the two thirds are paid every week, and
  # across a season that handed every goalkeeper in the game about a third of a
  # point a match he never earned.
  #
  # So it is counted the way the defensive actions are, and for the same reason:
  # how often he reaches three, then six, then nine. See #chance_of_clearing.
  def save_points(ranking)
    expected = record(ranking, "saves_per_90")
    return 0.0 unless expected.positive?

    (1..MOST_SAVE_POINTS).sum { |point| chance_of_clearing(expected, point * SAVES_PER_POINT) }
  end

  def goals(ranking)
    record(ranking, "expected_goals_per_90")
  end

  # A rate over a handful of minutes is mostly luck, so it is pulled towards
  # nothing until the minutes back it up.
  #
  # And once they have backed it up, the doubt lifts. Read as a bare share this
  # never reached one however much football it was given: a man who played every
  # minute of last season still had a seventh of his scoring shaved off for a
  # doubt his record had long since answered. Because it is a share of what he
  # scores, it took most from whoever scored most, which is how a permanent
  # haircut came to read as a bias against attackers. It was the largest single
  # error in the model at every position.
  #
  # So the curve is measured against a regular's season. That much football earns
  # full credit and only a record short of it is shrunk, which is all the doubt
  # was ever for.
  # Measured against a whole season and not against the football played so far.
  # Those are the same number in August and nothing alike in September: read
  # against the season to date, a man who played the only gameweek there has been
  # has played all of it, and one match would buy the full credit that a career is
  # meant to. One match is precisely the evidence UNPROVEN_MINUTES exists to
  # distrust.
  def credibility(ranking)
    played = football_seen(ranking)
    ceiling = PROVEN_MINUTES / (PROVEN_MINUTES + UNPROVEN_MINUTES)

    ((played / (played + UNPROVEN_MINUTES)) / ceiling).clamp(0.0, 1.0)
  end

  # Every minute we have watched him play, this season and last, because a rate is
  # only ever doubted for the football behind it. A man with a full campaign
  # behind him does not become an unknown quantity because a new season started.
  def football_seen(ranking)
    minutes_now(ranking).to_f + minutes_before(ranking).to_f
  end

  # THE THIRD TERM: the games in front of him, each counted for what it is worth
  # to this player. A team playing twice gets two goes at it and a blank week is
  # nought, which is the honest answer.
  #
  # An ordinary fixture is worth 1. A kind one is worth more to a defender than
  # to a forward, and a cruel one costs a goalkeeper less than it costs anybody,
  # because the same afternoon that denies him a clean sheet brings him saves.
  # See CLEAN_SHEET_SWING and the constants around it.
  def games_ahead(ranking)
    @games_ahead ||= {}
    @games_ahead[ranking.player_id] ||= fixtures_for(ranking).sum { |fixture| worth_of(ranking, fixture) }
  end

  # What this fixture is worth against an ordinary one, for this player.
  def worth_of(ranking, fixture)
    ordinary = points_per_90(ranking)
    return 1.0 unless ordinary.positive?

    points_per_90(ranking, fixture) / ordinary
  end

  # An unrated fixture counts as an ordinary one. Treating it as unplayable would
  # be a much bigger claim than the data supports.
  def difficulty_of(fixture, aspect = nil)
    (aspect && fixture[aspect]) || fixture[:difficulty] || AVERAGE_DIFFICULTY
  end

  def fixtures_for(ranking)
    @fixtures_by_team[ranking.team_id] || []
  end

  # What managers have committed to him: how many hold him, times what he cost them.
  def conviction(ranking)
    ownership(ranking) * price(ranking)**price_power
  end

  # This week's traffic as a share of the people who hold him. Neutral until FPL
  # publishes a manager count, which it does not do before the season starts, and
  # neutral in a week where nobody has moved.
  def transfer_factor(ranking)
    owners = owners_of(ranking)
    return 1.0 if owners.zero?

    net = stat(ranking, "transfers_in") - stat(ranking, "transfers_out")
    faded((1 + net / owners).clamp(EXODUS_FLOOR, INFLOW_CEILING), fixtures_for(ranking).size)
  end

  # This week's traffic, spread over the games ahead of him.
  #
  # Managers buy for the next match and sell on this week's news, so what they do
  # today says a good deal about Saturday and very little about April. Applied in
  # full to every game left, one good afternoon carried a man for the season:
  # Elvedi scored fourteen, was bought that week by nearly a third as many people as
  # already held him, and was credited with an extra seventh of his points until May.
  def faded(traffic, games)
    return traffic if games.zero?

    kept = traffic > 1 ? @buying_kept : @selling_kept
    1 + (traffic - 1) * (0...games).sum { |game| kept**game } / games
  end

  def owners_of(ranking)
    return 0.0 if @managers.zero?

    ownership(ranking) / 100.0 * @managers
  end

  def price(ranking)
    stat(ranking, "now_cost")
  end

  def ownership(ranking)
    stat(ranking, "selected_by_percent")
  end

  def stat(ranking, type)
    optional_stat(ranking, type) || 0.0
  end

  def optional_stat(ranking, type)
    @stats.dig(ranking.player_id, type)
  end

  # The figures the answer was multiplied from, as numbers. What they are called
  # and how they read is a job for the view.
  def working_for(ranking, ours, theirs)
    estimates(ranking, ours, theirs).merge(adjustments(ranking))
  end

  def estimates(ranking, ours, theirs)
    {
      minutes: (played_share(ranking) * availability(ranking) * FULL_MATCH).round,
      per_90: points_per_90(ranking).round(2),
      ours: ours&.round(2),
      crowd: theirs&.round(2),
      perf_factor: perf_factor(ranking, ours, theirs),
      calibration: calibration(ranking, ours, theirs).round(3)
    }
  end

  # How far the record moved the market for this player, as it shows in the score.
  # Nil where the market did not lead: a player the crowd cannot see, one nobody
  # owns, or one ruled out and left to his own record.
  def perf_factor(ranking, ours, theirs)
    return nil if ours.nil? || theirs.nil? || ruled_out?(ranking)

    nudge(ours, theirs).round(3)
  end

  def adjustments(ranking)
    {
      form: form_factor(ranking).round(3),
      games: games_ahead(ranking).round(3),
      transfers: transfer_factor(ranking).round(3),
      opponents: opponents_for(ranking)
    }
  end

  def opponents_for(ranking)
    fixtures_for(ranking).map do |fixture|
      { name: fixture[:opponent], home: fixture[:home], difficulty: fixture[:difficulty].to_i }
    end
  end
end
