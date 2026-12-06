class AddArtworkKindsToPictures < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    remove_check_constraint :pictures, "kind IN ('title', 'gameplay')", name: "pictures_kind"
    add_check_constraint :pictures, "kind IN ('title', 'gameplay', 'poster', 'landscape')", name: "pictures_kind"
  end
end
