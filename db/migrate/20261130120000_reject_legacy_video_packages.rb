class RejectLegacyVideoPackages < ActiveRecord::Migration[8.1]
  def up
    if connection.select_value("SELECT 1 FROM videos WHERE storage_key GLOB '*index.m3u8' LIMIT 1")
      raise "Remove videos stored as index.m3u8 packages before running this migration."
    end
  end

  def down
  end
end
