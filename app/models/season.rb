class Season < ApplicationRecord
  # The retired Play game kept its picks in a selections table that still points here.
  # Its model is gone; the foreign key alone now keeps a season with picks from being deleted.

  validates :name, presence: true, uniqueness: true

  def self.current = find_or_create_by!(name: name_for(Gameweek.ordered.first&.start_time || Time.current))

  def self.name_for(time)
    year = time.month >= 7 ? time.year : time.year - 1
    "#{year}/#{(year + 1).to_s.last(2)}"
  end
end
