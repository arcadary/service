require "rails_helper"

RSpec.describe "Admin games", type: :request do
  let(:headers) { { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("test-admin", "test-password") } }
  let!(:game) { create(:game, title: "Example Quest", developer: "Quest Studio", about: "Find the castle.") }
  let!(:release) { create(:release, game: game, machine_status: "works", year: 1987) }
  let!(:file) { create(:catalog_file, release: release) }
  let!(:other) { create(:game, title: "Example Race", developer: "Speed Studio") }
  let!(:other_release) { create(:release, game: other, system: "other", deck_status: "works", year: 1990) }

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("VALIDATION_REVIEWER_USERNAME").and_return("test-admin")
    allow(ENV).to receive(:[]).with("VALIDATION_REVIEWER_PASSWORD").and_return("test-password")
  end

  it "finds by title, developer, and exact SHA-1" do
    [ "example quest", "quest studio", file.sha1.upcase ].each do |query|
      get admin_games_path, params: { query: query }, headers: headers
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(game.title)
      expect(response.body).not_to include(other.title)
    end
  end

  it "finds by alternative title" do
    game.update!(titles: { "ja" => "Akumajō Dracula" })
    get admin_games_path, params: { query: "Akumajo" }, headers: headers
    expect(response.body).to include(game.title)
    expect(response.body).not_to include(other.title)
  end

  it "combines system, per-device result, and missing data" do
    get admin_games_path, params: { system: "nes", verification: "machine:works", missing: "cover" }, headers: headers
    expect(response.body).to include(game.title)
    expect(response.body).not_to include(other.title)

    get admin_games_path, params: { verification: "deck:works", missing: "about" }, headers: headers
    expect(response.body).to include(other.title)
    expect(response.body).not_to include(game.title)
  end

  it "filters verification on the selected system when a game has releases on three systems" do
    create(:release, game: game, system: "atari7800", machine_status: "works")
    create(:release, game: game, system: "atari2600")
    other_release.update!(system: "atari2600", machine_status: "works")

    get admin_games_path, params: { system: "atari2600", verification: "machine:works" }, headers: headers
    expect(response.body).to include(other.title)
    expect(response.body).not_to include(game.title)

    get admin_games_path, params: { system: "atari2600", verification: "machine:unknown" }, headers: headers
    expect(response.body).to include(game.title, "Steam Machine: Unknown")
    expect(response.body).not_to include(other.title)
  end

  it "shows both device statuses and attached media counts for each game" do
    release.update!(deck_status: "attention", deck_reason: "Text is hard to read.")
    create(:release, game: other, machine_status: "does_not_work")
    upload = Upload.create!(kind: "screenshot", state: "used", uploader: "test-admin", expires_at: 1.hour.from_now)
    game.pictures.create!(release: release, upload: upload, system: "nes", kind: "title", position: 0,
      width: 256, height: 240, sha256: "1" * 64, licence: "permission", storage_key: "pictures/example.png")
    video_upload = Upload.create!(kind: "video", state: "used", uploader: "test-admin", expires_at: 1.hour.from_now)
    game.videos.create!(file: file, upload: video_upload, system: "nes", kind: "playthrough", position: 0,
      title: "Playthrough", duration: 30, chapters: [ { "title" => "Opening", "start" => 0 } ], storage_key: "videos/example/chapters.vtt")

    get admin_games_path, headers: headers

    html = Nokogiri::HTML(response.body)
    headings = html.css("table th").map { |header| header.text.strip }
    expect(headings).to include(a_string_starting_with("Devices"), "Media")
    expect(html.css("th a[title^='Sort by']").map { |link| link["title"] }).to eq([ "Sort by Steam Machine", "Sort by Steam Deck" ])
    game_row = html.css("tbody tr").find { |row| row.text.include?(game.title) }
    other_row = html.css("tbody tr").find { |row| row.text.include?(other.title) }
    expect(game_row.text).to include("✓Steam Machine: Works", "!Steam Deck: Needs attention", "1 picture", "1 video")
    expect(other_row.text).to include("±Steam Machine: Mixed", "±Steam Deck: Mixed", "0 pictures", "0 videos")
  end

  it "sorts by earliest release year and offers a way to clear an empty result" do
    get admin_games_path, params: { query: "example", sort: "year", direction: "desc" }, headers: headers
    expect(response.body.index(other.title)).to be < response.body.index(game.title)

    get admin_games_path, params: { query: "no matching game" }, headers: headers
    expect(response.body).to include("No games match these filters", "Clear filters")
  end

  it "offers a private retry when the browser query is unavailable" do
    allow(GameBrowserService).to receive(:find).and_raise(GameBrowserService::Unavailable)

    get admin_games_path, params: { missing: "about" }, headers: headers
    expect(response).to have_http_status(:service_unavailable)
    expect(response.headers["Cache-Control"]).to eq("no-store")
    expect(response.body).to include("Games could not be loaded", "missing=about")
  end
end
