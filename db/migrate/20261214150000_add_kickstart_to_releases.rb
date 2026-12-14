class AddKickstartToReleases < ActiveRecord::Migration[8.1]
  def up
    add_column :releases, :kickstart, :string
    timestamp = connection.quote(Time.current)
    execute "UPDATE games SET updated_at = #{timestamp} WHERE id IN (SELECT game_id FROM releases WHERE system = 'amiga')"
    execute "UPDATE releases SET kickstart = 'a500-1.3', updated_at = #{timestamp} WHERE system = 'amiga'"
  end

  def down
    remove_column :releases, :kickstart
  end
end
