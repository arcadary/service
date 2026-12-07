class AddTitlesToGames < ActiveRecord::Migration[8.1]
  def change
    add_column :games, :titles, :json, default: {}, null: false
  end
end
