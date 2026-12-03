class AddControlsToGames < ActiveRecord::Migration[8.1]
  def change
    add_column :games, :controls, :json, default: [], null: false
  end
end
