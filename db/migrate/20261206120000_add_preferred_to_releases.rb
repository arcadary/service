class AddPreferredToReleases < ActiveRecord::Migration[8.1]
  class Game < ActiveRecord::Base
    self.table_name = "games"
  end

  class Release < ActiveRecord::Base
    self.table_name = "releases"
    belongs_to :game, class_name: "AddPreferredToReleases::Game", touch: true
  end

  def change
    add_column :releases, :preferred, :boolean, null: false, default: false
    add_index :releases, [ :game_id, :system ], unique: true, where: "preferred = 1", name: "index_preferred_release_per_game_system"

    up_only do
      Release.reset_column_information
      Release.joins(:game).find_by(games: { public_id: "the-legend-of-zelda-a-link-to-the-past" },
        system: "snes", dat_name: "Legend of Zelda, The - A Link to the Past (Europe)")&.update!(preferred: true)
    end
  end
end
