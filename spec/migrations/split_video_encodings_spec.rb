require "rails_helper"
require Rails.root.join("db/migrate/20261129000000_split_video_encodings")

RSpec.describe SplitVideoEncodings do
  it "turns every video into a video at the entry position titled after its game, plus an encoding, both under the existing public id" do
    stub_const("SplitVideoEncodingsMigrationRecord", Class.new(ActiveRecord::Base) { self.abstract_class = true })
    SplitVideoEncodingsMigrationRecord.establish_connection(adapter: "sqlite3", database: ":memory:")
    connection = SplitVideoEncodingsMigrationRecord.connection
    connection.create_table(:games) { |table| table.string :title, null: false }
    connection.create_table(:releases) { |table| table.references :game, null: false, foreign_key: true }
    connection.create_table(:videos) do |table|
      table.string :public_id, null: false
      table.references :release, null: false, foreign_key: true
      table.string :kind, null: false
      table.string :source_sha1, null: false
      table.json :capture, null: false
      table.json :verification
      table.json :files, null: false
      table.json :media, null: false
      table.timestamps
    end
    connection.add_index :videos, :public_id, unique: true
    connection.add_index :videos, [ :release_id, :kind ], unique: true
    connection.create_table(:compatibility_result_videos, id: false) { |table| table.integer :compatibility_result_id; table.integer :video_id }
    connection.execute("INSERT INTO games (id, title) VALUES (1, 'Chrono Trigger'), (2, 'Paradroid')")
    connection.execute("INSERT INTO releases (id, game_id) VALUES (10, 1), (20, 2)")
    connection.execute(<<~SQL)
      INSERT INTO videos (id, public_id, release_id, kind, source_sha1, capture, verification, files, media, created_at, updated_at) VALUES
      (3, 'aaaaaaaa-0000-4000-8000-000000000001', 10, 'playthrough', '#{'a' * 40}', '{"tool":"capture","version":"1","captured_at":"2026-11-28T11:00:00.000000Z"}',
       NULL, '[{"name":"index.m3u8","byte_size":120}]', '{"format":"fmp4","audio":null,"duration":292.884,"chapters":[]}', '2026-11-28 12:00:00', '2026-11-28 12:00:00'),
      (5, 'bbbbbbbb-0000-4000-8000-000000000002', 20, 'playthrough', '#{'b' * 40}', '{"tool":"capture","version":"2","captured_at":"2026-11-28T13:00:00.000000Z"}',
       '{"relationship":"trailing_padding"}', '[]', '{"format":"ts","audio":true,"duration":1783.059,"chapters":[]}', '2026-11-28 14:00:00', '2026-11-28 14:00:00')
    SQL
    connection.execute("INSERT INTO compatibility_result_videos (compatibility_result_id, video_id) VALUES (7, 3)")

    migration = described_class.new
    migration.define_singleton_method(:connection) { connection }
    migration.suppress_messages { migration.migrate(:up) }

    expect(connection.select_rows("SELECT id, public_id, release_id, kind, position, title FROM videos ORDER BY id")).to eq([
      [ 3, "aaaaaaaa-0000-4000-8000-000000000001", 10, "playthrough", 0, "Chrono Trigger" ],
      [ 5, "bbbbbbbb-0000-4000-8000-000000000002", 20, "playthrough", 0, "Paradroid" ]
    ])
    expect(connection.columns(:videos).map(&:name)).not_to include("source_sha1", "capture", "verification", "files", "media")
    encodings = connection.select_all("SELECT public_id, video_id, source_sha1, capture, verification, files, media, created_at FROM video_encodings ORDER BY video_id").to_a
    expect(encodings.map { |row| row.values_at("public_id", "video_id", "source_sha1", "created_at") }).to eq([
      [ "aaaaaaaa-0000-4000-8000-000000000001", 3, "a" * 40, "2026-11-28 12:00:00" ],
      [ "bbbbbbbb-0000-4000-8000-000000000002", 5, "b" * 40, "2026-11-28 14:00:00" ]
    ])
    expect(JSON.parse(encodings.first.fetch("media"))).to eq("format" => "fmp4", "audio" => nil, "duration" => 292.884, "chapters" => [])
    expect(JSON.parse(encodings.first.fetch("files"))).to eq([ { "name" => "index.m3u8", "byte_size" => 120 } ])
    expect(JSON.parse(encodings.last.fetch("verification"))).to eq("relationship" => "trailing_padding")
    expect(connection.select_rows("SELECT compatibility_result_id, video_id FROM compatibility_result_videos")).to eq([ [ 7, 3 ] ])
    expect(connection.foreign_keys(:video_encodings).map(&:to_table)).to eq([ "videos" ])
    expect(connection.table_exists?(:video_connections)).to be(true)
  ensure
    SplitVideoEncodingsMigrationRecord.connection_pool.disconnect!
  end
end
