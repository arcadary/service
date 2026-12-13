class AddInputOverridesToRecordings < ActiveRecord::Migration[8.1]
  def change
    add_column :recordings, :input_overrides, :json, default: {}, null: false
  end
end
