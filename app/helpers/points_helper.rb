# How a score is said. Every one of them is given as what it comes to a week, however far
# ahead it was worked out, so that five gameweeks and a single Saturday read on the same
# scale, which is also the scale the grades are struck on.
module PointsHelper
  def weekly_points(score, horizon)
    return "—" if score.nil?

    format("%.1f", score.to_f / Horizon.find(horizon).divisor)
  end

  # What a team is worth in a week. A tenth of a point means nothing across eleven players.
  def squad_points(squad) = (squad.expected_points.to_f / squad.reach.divisor).round

  # "expected points", and "expected points a week" where they have been read back to one.
  def points_unit(horizon, unit = "expected points")
    Horizon.find(horizon).total? ? "#{unit} a week" : unit
  end
end
