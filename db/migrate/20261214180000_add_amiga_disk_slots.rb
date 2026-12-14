class AddAmigaDiskSlots < ActiveRecord::Migration[8.1]
  def change
    add_column :releases, :disk_count, :integer
    add_column :releases, :amiga_drive_count, :integer
    add_column :files, :disk_number, :integer
  end
end
