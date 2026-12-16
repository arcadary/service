class AddVideoTimelineToRecordings < ActiveRecord::Migration[8.1]
  def change
    add_column :recordings, :video_timeline, :json
  end
end
