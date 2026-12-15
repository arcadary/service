class AddAmigaSetupToRecordings < ActiveRecord::Migration[8.1]
  def change
    add_column :recordings, :amiga_setup, :json
  end
end
