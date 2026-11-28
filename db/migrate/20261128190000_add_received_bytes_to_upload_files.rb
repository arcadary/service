class AddReceivedBytesToUploadFiles < ActiveRecord::Migration[8.1]
  def change
    add_column :upload_files, :received_bytes, :bigint, null: false, default: 0
    up_only { execute "UPDATE upload_files SET received_bytes = byte_size" }
    change_column_default :upload_files, :received_bytes, from: 0, to: nil
    change_column_null :upload_files, :sha256, true
  end
end
