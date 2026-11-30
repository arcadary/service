class CreateGameCachePurges < ActiveRecord::Migration[8.1]
  def change
    create_table :game_cache_purges do |table|
      table.string :game_id, null: false, index: { unique: true }
      table.string :generation, null: false
      table.datetime :created_at, null: false
    end

    create_table :game_cache_purge_windows do |table|
      table.datetime :next_request_at
      table.string :reservation
    end
  end
end
