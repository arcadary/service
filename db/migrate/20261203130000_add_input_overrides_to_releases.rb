class AddInputOverridesToReleases < ActiveRecord::Migration[8.1]
  def change
    add_column :releases, :input_overrides, :json, default: {}, null: false
  end
end
