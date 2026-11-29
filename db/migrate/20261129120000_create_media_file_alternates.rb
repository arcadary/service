class CreateMediaFileAlternates < ActiveRecord::Migration[8.1]
  def change
    create_table :media_file_alternates do |t|
      t.references :media_file, null: false, foreign_key: true
      t.string :sha1, null: false
      t.integer :size
      t.string :format
      t.text :reason, null: false
      t.string :added_by, null: false
      t.timestamps
    end
    add_index :media_file_alternates, :sha1, unique: true
  end
end
