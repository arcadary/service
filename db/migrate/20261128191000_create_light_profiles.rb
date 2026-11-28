class CreateLightProfiles < ActiveRecord::Migration[8.1]
  def change
    create_table :light_profiles do |t|
      t.string :public_id, null: false
      t.string :system, null: false
      t.timestamps
    end
    add_index :light_profiles, :public_id, unique: true

    create_table :light_profile_revisions do |t|
      t.references :light_profile, null: false, foreign_key: true, index: false
      t.integer :number, null: false
      t.json :document, null: false
      t.text :observed, null: false
      t.string :reviewer, null: false
      t.datetime :created_at, null: false
      t.datetime :withdrawn_at
      t.text :withdrawal_reason
    end
    add_index :light_profile_revisions, [ :light_profile_id, :number ], unique: true

    create_join_table :light_profile_revisions, :media_files, table_name: :light_profile_revision_files do |t|
      t.index [ :light_profile_revision_id, :media_file_id ], unique: true, name: "index_light_profile_revision_files_unique"
      t.index :media_file_id
    end
    add_foreign_key :light_profile_revision_files, :light_profile_revisions
    add_foreign_key :light_profile_revision_files, :media_files
  end
end
