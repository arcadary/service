class AddReviewStatusToPictures < ActiveRecord::Migration[8.1]
  def up
    add_column :pictures, :review_status, :string
    add_index :pictures, [ :review_status, :id ]
    execute "UPDATE pictures SET review_status = 'pending' WHERE system = 'nes' AND width * 3 = height * 2"
  end

  def down
    remove_index :pictures, [ :review_status, :id ]
    remove_column :pictures, :review_status
  end
end
