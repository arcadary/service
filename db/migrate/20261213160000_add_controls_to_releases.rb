class AddControlsToReleases < ActiveRecord::Migration[8.1]
  def change
    add_column :releases, :controls, :json, default: [], null: false
  end
end
