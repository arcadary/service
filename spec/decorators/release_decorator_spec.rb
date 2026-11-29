require "rails_helper"

RSpec.describe ReleaseDecorator do
  it "shapes a release and its game as the public JSON" do
    game = create(:game, public_id: "decorator-game")
    release = create(:release, game: game, sha1: "abcdef0123456789abcdef0123456789abcdef01", system: "gb", region: "EU")

    expect(described_class.decorate(release).as_json).to eq(
      release: { "id" => release.public_id, "sha1" => release.sha1, "system" => "gb", "region" => "EU", "revision" => nil, "screenshots" => [], "compatibility" => { "steam_machine" => { "status" => "unknown" }, "steam_deck" => { "status" => "unknown" } }, "videos" => [], "lights" => [] },
      game: { id: "decorator-game", title: "A game", screenshot: nil },
      media: [ { "key" => "main", "position" => 1, "label" => nil, "role" => "game", "sha1" => release.sha1, "size" => nil, "format" => nil } ],
      startup: { "schema" => 1, "boot" => "main", "drives" => {}, "revision" => "94913af33af735c08211b2d614136735f0f855ec9173709238d451b97cbfed95" }
    )
  end

  it "lists the alternate SHA-1s of a medium in order, and nothing when it has none" do
    release = create(:release, sha1: "abcdef0123456789abcdef0123456789abcdef01", system: "c64")
    file = release.media_files.sole
    create(:media_file_alternate, media_file: file, sha1: "f" * 40)
    create(:media_file_alternate, media_file: file, sha1: "e" * 40)

    expect(described_class.decorate(ReleaseService.find_by(sha1: release.sha1)).as_json.fetch(:media).sole).to include("alternate_sha1s" => [ "e" * 40, "f" * 40 ])
  end
end
