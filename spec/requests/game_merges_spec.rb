require "rails_helper"
require_relative "../support/mcp_helpers"

RSpec.describe "Merging duplicate games", type: :request do
  include McpHelpers

  let!(:target) { create(:game, public_id: "star-quest", title: "Star Quest", developer: "Orbit") }
  let!(:source) { create(:game, public_id: "star-quest-n64", title: "Star Quest (N64)", developer: "Port House", genre: "Action") }

  before do
    host! "localhost"
    stub_admin_credentials
    allow(Rails.application.config.x).to receive(:cdn_purge).and_return(true)
  end

  def picture(game:, kind:, sha256:, release: nil, position: 0)
    game.pictures.create!(release: release, system: release&.system, kind: kind, position: position, sha256: sha256 * 64,
      upload: UploadService.create(kind: "screenshot", uploader: "Ben"), storage_key: "screenshots/#{game.public_id}/#{sha256}.png",
      width: 200, height: 300, licence: "CC BY 4.0")
  end

  def video(file:)
    release = file.release
    upload = UploadService.create(kind: "video", uploader: "Ben")
    release.game.videos.create!(file: file, upload: upload, system: release.system, kind: "playthrough", position: 0, title: "Run",
      storage_key: "videos/#{upload.public_id}/chapters.vtt", duration: 10, chapters: [ { "start" => 0, "title" => "Start" } ])
  end

  def merge
    mcp_tool(name: "merge_games", source_id: source.public_id, target_id: target.public_id)
  end

  it "moves everything on the duplicate, keeps the target's facts and retires the duplicate's ID" do
    kept = create(:catalog_file, release: create(:release, game: target, system: "snes"))
    moved = create(:catalog_file, release: create(:release, game: source, system: "snes", preferred: true, deck_status: "works"))
    source.update!(preferred_system: "snes")
    profile = ControllerProfileService.save(game: source, system: "snes", name: "Gamepad", bindings: { pad_lt: "l" }, release_ids: [ moved.release_id ])
    first = picture(game: target, kind: "gameplay", sha256: "a", release: kept.release)
    second = picture(game: source, kind: "gameplay", sha256: "b", release: moved.release)
    poster = picture(game: source, kind: "poster", sha256: "c")
    moved_video = video(file: moved)
    recording = Recording.create!(video: moved_video, release: moved.release, file: moved, core_name: "bsnes", core_version: "1", video_start: 0,
      frames: 10, inputs: [ [ 0, 10 ] ], checkpoints: [ { "frame" => 10, "picture_sha1" => "a" * 40 } ], uploader: "Ben")

    expect {
      expect(merge).to include("id" => "star-quest", "title" => "Star Quest", "developer" => "Orbit", "genre" => "Action", "preferred_system" => "snes")
    }.to have_enqueued_job(CdnPurgeJob).with(files: [ CatalogService.file_url(sha1: moved.sha1) ], prefixes: [])
      .and have_enqueued_job(CdnPurgeJob).with(files: [ CatalogService.game_url(public_id: "star-quest-n64") ], prefixes: []).at_least(:once)

    expect(target.reload.releases).to contain_exactly(kept.release, moved.release)
    expect(moved.release.reload).to have_attributes(preferred: true, deck_status: "works", controller_profile: profile)
    expect(target.controller_profiles).to contain_exactly(profile)
    expect(target.pictures.where(kind: "gameplay").pluck(:id, :position)).to eq([ [ first.id, 0 ], [ second.id, 1 ] ])
    expect(target.cover).to eq(poster)
    expect(target.videos.pluck(:id, :position)).to eq([ [ moved_video.id, 0 ] ])
    expect(recording.reload).to be_valid
    expect(GameCachePurge.pluck(:game_id)).to include("star-quest", "star-quest-n64")
    get "/v1/games/star-quest-n64.json"
    expect(response).to have_http_status(:not_found)
    get "/v1/files/#{moved.sha1}.json"
    expect(response.parsed_body).to include("game_id" => "star-quest")
  end

  {
    "poster" => -> { [ source, target ].zip(%w[a b]) { |game, sha256| picture(game: game, kind: "poster", sha256: sha256) } },
    "video" => -> { [ source, target ].each { |game| video(file: create(:catalog_file, release: create(:release, game: game, system: "nes"))) } },
    "preferred_release" => -> { [ source, target ].each { |game| create(:release, game: game, preferred: true) } },
    "controller_profile" => -> { [ source, target ].each { |game| ControllerProfileService.save(game: game, system: "snes", name: "Pad", bindings: {}) } },
    "controls" => -> { [ source, target ].zip(%w[Jump Run]) { |game, action| game.update!(controls: [ { button: "a", action: action } ]) } }
  }.each do |reason, setup|
    it "refuses a #{reason} clash and changes nothing" do
      release = create(:release, game: source, system: "n64")
      instance_exec(&setup)
      expect(merge).to eq("code" => "merge_conflict", "reason" => reason)
      expect(release.reload.game).to eq(source)
    end
  end

  it "refuses to merge a game into itself or an unknown game" do
    expect(mcp_tool(name: "merge_games", source_id: source.public_id, target_id: source.public_id)).to eq("code" => "merge_conflict", "reason" => "same_game")
    expect(mcp_tool(name: "merge_games", source_id: source.public_id, target_id: "missing")).to eq("code" => "not_found")
    expect(Game.exists?(source.id)).to be(true)
  end

  it "finds, reviews and confirms a merge in the admin" do
    release = create(:release, game: source, system: "n64", dat_name: "Star Quest (USA)")
    headers = { "Authorization" => admin_authorization }
    get admin_game_path(source.public_id), headers: headers
    expect(response.body).to include(admin_merge_game_path(source.public_id))
    get admin_merge_game_path(source.public_id), params: { query: "star", target_id: target.public_id }, headers: headers
    expect(response.headers["Cache-Control"]).to eq("no-store")
    expect(response.body).to include("Star Quest (USA)", "This cannot be undone", "Merge and delete star-quest-n64")
    expect(release.reload.game).to eq(source)

    post admin_merge_game_path(source.public_id), params: { target_id: target.public_id }, headers: headers
    expect(response).to redirect_to(admin_game_path(target.public_id))
    expect(release.reload.game).to eq(target)
  end

  it "shows a clash in the admin instead of the confirm button" do
    [ source, target ].zip(%w[a b]) { |game, sha256| picture(game: game, kind: "poster", sha256: sha256) }
    headers = { "Authorization" => admin_authorization }
    get admin_merge_game_path(source.public_id), params: { target_id: target.public_id }, headers: headers
    expect(response.body).to include("Both games have a poster")
    expect(response.body).not_to include("Merge and delete")
    post admin_merge_game_path(source.public_id), params: { target_id: target.public_id }, headers: headers
    expect(response).to have_http_status(:conflict)
  end
end
