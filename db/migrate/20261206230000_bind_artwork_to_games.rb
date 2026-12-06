class BindArtworkToGames < ActiveRecord::Migration[8.1]
  # SQLite rebuilds the table here. Inside a transaction foreign keys stay on and the rebuild clears games.cover_picture_id.
  disable_ddl_transaction!

  # games.cover_picture_id stays for one deploy so the previous version can still run.
  def up
    duplicates = select_value("SELECT COUNT(*) FROM (SELECT 1 FROM pictures WHERE kind IN ('poster', 'landscape') GROUP BY game_id, kind HAVING COUNT(*) > 1)")
    raise "Keep one poster and one landscape per game before migrating." if duplicates.positive?

    change_column_null :pictures, :system, true
    change_column_null :pictures, :release_id, true
    transaction do
      execute "UPDATE pictures SET system = NULL, release_id = NULL, position = 0 WHERE kind IN ('poster', 'landscape')"
      # Portrait covers were published as screenshots. Native Atari captures are also taller than wide, up to 160 pixels wide.
      execute <<~SQL
        UPDATE pictures SET kind = 'poster', system = NULL, release_id = NULL, position = 0
        WHERE id IN (SELECT cover_picture_id FROM games) AND kind IN ('title', 'gameplay') AND height > width AND width > 320
          AND game_id NOT IN (SELECT game_id FROM pictures WHERE kind = 'poster')
      SQL
      execute "UPDATE games SET updated_at = CURRENT_TIMESTAMP WHERE id IN (SELECT game_id FROM pictures WHERE kind IN ('poster', 'landscape'))"
    end
    add_index :pictures, [ :game_id, :kind ], unique: true, where: "kind IN ('poster', 'landscape')", name: "index_pictures_on_game_artwork"
    add_check_constraint :pictures,
      "CASE WHEN kind IN ('poster', 'landscape') THEN system IS NULL AND release_id IS NULL ELSE system IS NOT NULL AND release_id IS NOT NULL END",
      name: "pictures_source"
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
