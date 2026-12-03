class AddIsSampleToVideos < ActiveRecord::Migration[8.1]
  def change
    add_column :videos, :is_sample, :boolean, null: false, default: false
  end
end
