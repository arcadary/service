class CreateSharedDisks < ActiveRecord::Migration[8.1]
  def change
    create_table :shared_disks do |t|
      t.references :release, null: false, foreign_key: true, index: false
      t.references :file, null: false, foreign_key: true
      t.timestamps
      t.index [ :release_id, :file_id ], unique: true
    end
  end
end
