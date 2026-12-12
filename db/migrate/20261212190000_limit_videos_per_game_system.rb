class LimitVideosPerGameSystem < ActiveRecord::Migration[8.1]
  def up
    duplicates = select_rows(<<~SQL)
      SELECT games.public_id, videos.system FROM videos
      JOIN games ON games.id = videos.game_id
      GROUP BY videos.game_id, videos.system HAVING COUNT(*) > 1
    SQL
    if duplicates.any?
      raise ActiveRecord::MigrationError, "Choose one video per game and system before migrating: #{duplicates.map { |pair| pair.join('/') }.join(', ')}"
    end

    add_index :videos, [ :game_id, :system ], unique: true
    remove_index :videos, [ :game_id, :system, :kind, :position ]
    execute "UPDATE videos SET position = 0 WHERE position <> 0"
  end

  def down
    add_index :videos, [ :game_id, :system, :kind, :position ], unique: true
    remove_index :videos, [ :game_id, :system ]
  end
end
