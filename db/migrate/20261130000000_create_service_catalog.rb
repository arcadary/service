class CreateServiceCatalog < ActiveRecord::Migration[8.1]
  def change
    create_table :games do |t|
      t.text :public_id, null: false, index: { unique: true }
      t.text :title, null: false
      t.text :developer
      t.text :genre
      t.integer :players
      t.text :about
      t.text :impact
      t.text :significance
      t.timestamps
    end

    create_table :releases do |t|
      t.references :game, null: false, foreign_key: true
      t.text :system, null: false
      t.text :region
      t.text :revision
      t.text :label
      t.integer :year
      t.text :publisher
      t.text :dat_name, null: false
      t.index %i[system dat_name], unique: true
      %w[emulator machine deck].each do |layer|
        t.text "#{layer}_status", null: false, default: "unknown"
        t.text "#{layer}_reason"
        t.text "#{layer}_core_version"
        t.datetime "#{layer}_tested_at"
        t.check_constraint "#{layer}_status IN ('works', 'attention', 'does_not_work', 'unknown')", name: "releases_#{layer}_status"
        t.check_constraint "#{layer}_status != 'attention' OR length(trim(coalesce(#{layer}_reason, ''))) > 0",
          name: "releases_#{layer}_attention_reason"
      end
      t.timestamps
    end

    create_table :files do |t|
      t.text :sha1, null: false, index: { unique: true }
      t.references :release, null: false, foreign_key: true
      t.text :status, null: false
      t.text :source, null: false
      t.text :note
      t.integer :size
      t.check_constraint "length(sha1) = 40 AND length(CAST(sha1 AS BLOB)) = 40 AND sha1 NOT GLOB '*[^0-9a-f]*'", name: "files_sha1"
      t.check_constraint "status IN ('verified', 'unverified')", name: "files_status"
      t.check_constraint "source IN ('dat', 'admin')", name: "files_source"
      t.check_constraint "source != 'admin' OR length(trim(coalesce(note, ''))) > 0", name: "files_admin_note"
      t.timestamps
    end

    create_table :uploads do |t|
      t.text :public_id, null: false, index: { unique: true }
      t.text :kind, null: false
      t.text :state, null: false, default: "open"
      t.text :rejection_reason
      t.text :uploader, null: false
      t.datetime :expires_at, null: false, index: true
      t.check_constraint "kind IN ('screenshot', 'video')", name: "uploads_kind"
      t.check_constraint "state IN ('open', 'checking', 'confirmed', 'rejected', 'used')", name: "uploads_state"
      t.timestamps
    end

    create_table :upload_files do |t|
      t.references :upload, null: false, foreign_key: true, index: false
      t.text :name, null: false
      t.integer :byte_size, null: false
      t.integer :received_bytes, null: false
      t.text :sha256
      t.text :content_type, null: false
      t.index %i[upload_id name], unique: true
      t.timestamps
    end

    create_table :pictures do |t|
      t.references :game, null: false, foreign_key: true, index: false
      t.text :system, null: false
      t.references :release, null: false, foreign_key: true, index: false
      t.references :upload, null: false, foreign_key: true, index: false
      t.text :kind, null: false
      t.integer :position, null: false
      t.text :storage_key, null: false, index: { unique: true }
      t.text :sha256, null: false
      t.integer :width, null: false
      t.integer :height, null: false
      t.text :licence, null: false
      t.index %i[game_id system kind position], unique: true
      t.index %i[game_id sha256], unique: true
      t.check_constraint "kind IN ('title', 'gameplay')", name: "pictures_kind"
      t.timestamps
    end

    create_table :videos do |t|
      t.text :public_id, null: false, index: { unique: true }
      t.references :game, null: false, foreign_key: true, index: false
      t.text :system, null: false
      t.references :file, null: false, foreign_key: { to_table: :files }, index: false
      t.references :upload, null: false, foreign_key: true, index: false
      t.text :kind, null: false
      t.text :title, null: false
      t.integer :position, null: false
      t.text :storage_key, null: false, index: { unique: true }
      t.integer :duration, null: false
      t.json :chapters, null: false
      t.index %i[game_id system kind position], unique: true
      t.check_constraint "kind IN ('playthrough')", name: "videos_kind"
      t.timestamps
    end

    add_reference :games, :cover_picture, foreign_key: { to_table: :pictures, on_delete: :nullify }, index: false
  end
end
