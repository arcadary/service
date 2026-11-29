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

  it "finds by title, developer, and exact headerless SHA-1" do
    [ "example quest", "quest studio", file.sha1.upcase ].each do |query|
      get admin_games_path, params: { query: query }, headers: headers
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(game.title)
      expect(response.body).not_to include(other.title)
    end
  end

  it "combines system, per-device result, and missing data" do
    get admin_games_path, params: { system: "nes", verification: "machine:works", missing: "cover" }, headers: headers
    expect(response.body).to include(game.title)
    expect(response.body).not_to include(other.title)

    get admin_games_path, params: { verification: "deck:works", missing: "about" }, headers: headers
    expect(response.body).to include(other.title)
    expect(response.body).not_to include(game.title)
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
