class SplitVideoEncodings < ActiveRecord::Migration[8.1]
  def up
    create_table :video_encodings do |t|
      t.string :public_id, null: false
      t.references :video, null: false, index: { unique: true }
      t.string :source_sha1, null: false
      t.json :capture, null: false
      t.json :verification
      t.json :files, null: false
      t.json :media, null: false
      t.timestamps
    end
    add_index :video_encodings, :public_id, unique: true
    execute <<~SQL.squish
      INSERT INTO video_encodings (public_id, video_id, source_sha1, capture, verification, files, media, created_at, updated_at)
      SELECT public_id, id, source_sha1, capture, verification, files, media, created_at, updated_at FROM videos
    SQL

    add_column :videos, :position, :integer
    add_column :videos, :title, :string
    execute <<~SQL.squish
      UPDATE videos SET position = 0,
      title = (SELECT games.title FROM releases JOIN games ON games.id = releases.game_id WHERE releases.id = videos.release_id)
    SQL
    change_column_null :videos, :position, false
    change_column_null :videos, :title, false
    remove_index :videos, [ :release_id, :kind ]
    add_index :videos, [ :release_id, :kind, :position ], unique: true
    remove_columns :videos, :source_sha1, :capture, :verification, :files, :media
    add_foreign_key :video_encodings, :videos

    create_table :video_connections do |t|
      t.references :source_video, null: false, index: false, foreign_key: { to_table: :videos }
      t.references :target_video, null: false, foreign_key: { to_table: :videos }
      t.integer :position, null: false
      t.string :label
      t.timestamps
    end
    add_index :video_connections, [ :source_video_id, :position ], unique: true
    add_index :video_connections, [ :source_video_id, :target_video_id ], unique: true
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
