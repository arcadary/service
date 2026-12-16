class AddMameShortnameToReleases < ActiveRecord::Migration[8.1]
  def change
    add_column :releases, :mame_shortname, :string
  end
end
