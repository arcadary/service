# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_16_210000) do
  create_table "controller_profiles", force: :cascade do |t|
    t.integer "game_id", null: false
    t.string "system", null: false
    t.string "name", null: false
    t.json "bindings", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["game_id", "system", "name"], name: "index_controller_profiles_on_game_id_and_system_and_name", unique: true
    t.index ["game_id"], name: "index_controller_profiles_on_game_id"
  end

  create_table "files", force: :cascade do |t|
    t.text "sha1", null: false
    t.integer "release_id", null: false
    t.text "status", null: false
    t.text "source", null: false
    t.text "note"
    t.integer "size"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "disk_number"
    t.index ["release_id"], name: "index_files_on_release_id"
    t.index ["sha1"], name: "index_files_on_sha1", unique: true
    t.check_constraint "length(sha1) = 40 AND length(CAST(sha1 AS BLOB)) = 40 AND sha1 NOT GLOB '*[^0-9a-f]*'", name: "files_sha1"
    t.check_constraint "source != 'admin' OR length(trim(coalesce(note, ''))) > 0", name: "files_admin_note"
    t.check_constraint "source IN ('dat', 'admin')", name: "files_source"
    t.check_constraint "status IN ('verified', 'unverified')", name: "files_status"
  end

  create_table "game_cache_purge_windows", force: :cascade do |t|
    t.datetime "next_request_at"
    t.string "reservation"
  end

  create_table "game_cache_purges", force: :cascade do |t|
    t.string "game_id", null: false
    t.string "generation", null: false
    t.datetime "created_at", null: false
    t.index ["game_id"], name: "index_game_cache_purges_on_game_id", unique: true
  end

  create_table "games", force: :cascade do |t|
    t.text "public_id", null: false
    t.text "title", null: false
    t.text "developer"
    t.text "genre"
    t.integer "players"
    t.text "about"
    t.text "impact"
    t.text "significance"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "cover_picture_id"
    t.json "controls", default: [], null: false
    t.json "titles", default: {}, null: false
    t.text "preferred_system"
    t.index ["public_id"], name: "index_games_on_public_id", unique: true
  end

  create_table "pictures", force: :cascade do |t|
    t.integer "game_id", null: false
    t.text "system"
    t.integer "release_id"
    t.integer "upload_id", null: false
    t.text "kind", null: false
    t.integer "position", null: false
    t.text "storage_key", null: false
    t.text "sha256", null: false
    t.integer "width", null: false
    t.integer "height", null: false
    t.text "licence", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "review_status"
    t.index ["game_id", "kind"], name: "index_pictures_on_game_artwork", unique: true, where: "kind IN ('poster', 'landscape')"
    t.index ["game_id", "sha256"], name: "index_pictures_on_game_id_and_sha256", unique: true
    t.index ["game_id", "system", "kind", "position"], name: "index_pictures_on_game_id_and_system_and_kind_and_position", unique: true
    t.index ["review_status", "id"], name: "index_pictures_on_review_status_and_id"
    t.index ["storage_key"], name: "index_pictures_on_storage_key", unique: true
    t.check_constraint "CASE WHEN kind IN ('poster', 'landscape') THEN system IS NULL AND release_id IS NULL ELSE system IS NOT NULL AND release_id IS NOT NULL END", name: "pictures_source"
    t.check_constraint "kind IN ('title', 'gameplay', 'poster', 'landscape')", name: "pictures_kind"
  end

  create_table "recordings", force: :cascade do |t|
    t.text "public_id", null: false
    t.integer "video_id", null: false
    t.integer "release_id", null: false
    t.integer "file_id", null: false
    t.text "core_name", null: false
    t.text "core_version", null: false
    t.integer "video_start", null: false
    t.integer "frames", null: false
    t.json "inputs", null: false
    t.json "checkpoints", null: false
    t.text "uploader", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.json "input_overrides", default: {}, null: false
    t.json "amiga_setup"
    t.json "video_timeline"
    t.index ["file_id"], name: "index_recordings_on_file_id"
    t.index ["public_id"], name: "index_recordings_on_public_id", unique: true
    t.index ["release_id"], name: "index_recordings_on_release_id"
    t.index ["video_id", "release_id"], name: "index_recordings_on_video_id_and_release_id", unique: true
    t.check_constraint "frames > 0 AND video_start >= 0 AND video_start < frames", name: "recordings_frames"
  end

  create_table "releases", force: :cascade do |t|
    t.integer "game_id", null: false
    t.text "system", null: false
    t.text "region"
    t.text "revision"
    t.text "label"
    t.integer "year"
    t.text "publisher"
    t.text "dat_name", null: false
    t.text "emulator_status", default: "unknown", null: false
    t.text "emulator_reason"
    t.text "emulator_core_version"
    t.datetime "emulator_tested_at"
    t.text "machine_status", default: "unknown", null: false
    t.text "machine_reason"
    t.text "machine_core_version"
    t.datetime "machine_tested_at"
    t.text "deck_status", default: "unknown", null: false
    t.text "deck_reason"
    t.text "deck_core_version"
    t.datetime "deck_tested_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.json "input_overrides", default: {}, null: false
    t.integer "controller_profile_id"
    t.boolean "preferred", default: false, null: false
    t.json "controls", default: [], null: false
    t.string "kickstart"
    t.integer "disk_count"
    t.integer "amiga_drive_count"
    t.string "mame_shortname"
    t.index ["controller_profile_id"], name: "index_releases_on_controller_profile_id"
    t.index ["game_id", "system"], name: "index_preferred_release_per_game_system", unique: true, where: "preferred = 1"
    t.index ["game_id"], name: "index_releases_on_game_id"
    t.index ["system", "dat_name"], name: "index_releases_on_system_and_dat_name", unique: true
    t.check_constraint "deck_status != 'attention' OR length(trim(coalesce(deck_reason, ''))) > 0", name: "releases_deck_attention_reason"
    t.check_constraint "deck_status IN ('works', 'attention', 'does_not_work', 'unknown')", name: "releases_deck_status"
    t.check_constraint "emulator_status != 'attention' OR length(trim(coalesce(emulator_reason, ''))) > 0", name: "releases_emulator_attention_reason"
    t.check_constraint "emulator_status IN ('works', 'attention', 'does_not_work', 'unknown')", name: "releases_emulator_status"
    t.check_constraint "machine_status != 'attention' OR length(trim(coalesce(machine_reason, ''))) > 0", name: "releases_machine_attention_reason"
    t.check_constraint "machine_status IN ('works', 'attention', 'does_not_work', 'unknown')", name: "releases_machine_status"
  end

  create_table "shared_disks", force: :cascade do |t|
    t.integer "release_id", null: false
    t.integer "file_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["file_id"], name: "index_shared_disks_on_file_id"
    t.index ["release_id", "file_id"], name: "index_shared_disks_on_release_id_and_file_id", unique: true
  end

  create_table "upload_files", force: :cascade do |t|
    t.integer "upload_id", null: false
    t.text "name", null: false
    t.integer "byte_size", null: false
    t.integer "received_bytes", null: false
    t.text "sha256"
    t.text "content_type", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["upload_id", "name"], name: "index_upload_files_on_upload_id_and_name", unique: true
  end

  create_table "uploads", force: :cascade do |t|
    t.text "public_id", null: false
    t.text "kind", null: false
    t.text "state", default: "open", null: false
    t.text "rejection_reason"
    t.text "uploader", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_uploads_on_expires_at"
    t.index ["public_id"], name: "index_uploads_on_public_id", unique: true
    t.check_constraint "kind IN ('screenshot', 'video', 'recording')", name: "uploads_kind"
    t.check_constraint "state IN ('open', 'checking', 'confirmed', 'rejected', 'used')", name: "uploads_state"
  end

  create_table "videos", force: :cascade do |t|
    t.text "public_id", null: false
    t.integer "game_id", null: false
    t.text "system", null: false
    t.integer "file_id", null: false
    t.integer "upload_id", null: false
    t.text "kind", null: false
    t.text "title", null: false
    t.integer "position", null: false
    t.text "storage_key", null: false
    t.integer "duration", null: false
    t.json "chapters", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "is_sample", default: false, null: false
    t.index ["game_id", "system"], name: "index_videos_on_game_id_and_system", unique: true
    t.index ["public_id"], name: "index_videos_on_public_id", unique: true
    t.index ["storage_key"], name: "index_videos_on_storage_key", unique: true
    t.check_constraint "kind IN ('playthrough')", name: "videos_kind"
  end

  add_foreign_key "controller_profiles", "games"
  add_foreign_key "files", "releases"
  add_foreign_key "games", "pictures", column: "cover_picture_id", on_delete: :nullify
  add_foreign_key "pictures", "games"
  add_foreign_key "pictures", "releases"
  add_foreign_key "pictures", "uploads"
  add_foreign_key "recordings", "files"
  add_foreign_key "recordings", "releases"
  add_foreign_key "recordings", "videos"
  add_foreign_key "releases", "controller_profiles"
  add_foreign_key "releases", "games"
  add_foreign_key "shared_disks", "files"
  add_foreign_key "shared_disks", "releases"
  add_foreign_key "upload_files", "uploads"
  add_foreign_key "videos", "files"
  add_foreign_key "videos", "games"
  add_foreign_key "videos", "uploads"
end
