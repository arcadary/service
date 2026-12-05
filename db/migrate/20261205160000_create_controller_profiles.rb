class CreateControllerProfiles < ActiveRecord::Migration[8.1]
  def change
    create_table :controller_profiles do |t|
      t.references :game, null: false, foreign_key: true
      t.string :system, null: false
      t.string :name, null: false
      t.json :bindings, null: false, default: {}
      t.timestamps
      t.index [ :game_id, :system, :name ], unique: true
    end
    add_reference :releases, :controller_profile, foreign_key: true
  end
end
