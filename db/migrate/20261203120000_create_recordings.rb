class CreateRecordings < ActiveRecord::Migration[8.1]
  def change
    create_table :recordings do |t|
      t.text :public_id, null: false, index: { unique: true }
      t.references :video, null: false, foreign_key: true, index: false
      t.references :release, null: false, foreign_key: true
      t.references :file, null: false, foreign_key: { to_table: :files }
      t.text :core_name, null: false
      t.text :core_version, null: false
      t.integer :video_start, null: false
      t.integer :frames, null: false
      t.json :inputs, null: false
      t.json :checkpoints, null: false
      t.text :uploader, null: false
      t.index %i[video_id release_id], unique: true
      t.check_constraint "frames > 0 AND video_start >= 0 AND video_start < frames", name: "recordings_frames"
      t.timestamps
    end

    remove_check_constraint :uploads, "kind IN ('screenshot', 'video')", name: "uploads_kind"
    add_check_constraint :uploads, "kind IN ('screenshot', 'video', 'recording')", name: "uploads_kind"
  end
end
