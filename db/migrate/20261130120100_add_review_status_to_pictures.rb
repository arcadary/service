class AddReviewStatusToPictures < ActiveRecord::Migration[8.1]
  def up
    add_column :pictures, :review_status, :string
    add_index :pictures, [ :review_status, :id ]
    execute <<~SQL
      UPDATE pictures SET review_status = 'pending'
      WHERE system = 'nes' AND width * 3 = height * 2
        AND id IN (SELECT cover_picture_id FROM games WHERE cover_picture_id IS NOT NULL)
    SQL
  end

  def down
    remove_index :pictures, [ :review_status, :id ]
    remove_column :pictures, :review_status
  end
end
