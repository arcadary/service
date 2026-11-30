require "rails_helper"
require_relative "../support/screenshot_helpers"
require_relative "../support/video_package_helpers"

RSpec.describe "Catalog media over MCP", type: :request do
  include ScreenshotHelpers
  include VideoPackageHelpers

  before do
    host! "localhost"
    stub_admin_credentials
  end

  it "publishes pictures for the game, selects the cover and falls back after cover removal" do
    release = create(:release)
    upload = confirmed_screenshot(bytes: png)
    title = mcp_tool(name: "upload_screenshot", upload_id: upload.public_id, release_id: release.id, kind: "title",
      licence: "CC BY 4.0")
    other_release = create(:release, game: release.game)
    other = confirmed_screenshot(bytes: png(pixel: "\xff\0\0\xff".b))
    picture = mcp_tool(name: "upload_screenshot", upload_id: other.public_id, release_id: other_release.id, kind: "gameplay",
      licence: "CC BY 4.0")
    game_id = release.game.public_id
    expect(mcp_tool(name: "edit_game", id: game_id, cover_picture_id: picture.fetch("id"))
      .dig("cover_picture", "url")).to eq(picture.fetch("url"))
    mcp_tool(name: "remove_screenshot", picture_id: picture.fetch("id"))
    get "/v1/games/#{game_id}.json"
    expect(response.parsed_body.dig("cover_picture", "url")).to eq(title.fetch("url"))
    expect(response.parsed_body.fetch("pictures").sole.keys).not_to include("uploader", "release_id")
    expect(response.body).not_to include(admin_username)
    expect(response.parsed_body.fetch("releases").size).to eq(2)
  end

  it "publishes and re-encodes a video, keeping its ID and removing its old files" do
    allow(Rails.application.config.x).to receive(:cdn_purge).and_return(true)
    file = create(:catalog_file)
    files = video_package_files
    first = confirmed_upload(kind: "video", files: files)
    second = confirmed_upload(kind: "video", files: files)
    inputs = { kind: "playthrough", sha1: file.sha1 }
    video = mcp_tool(name: "upload_video", **inputs, upload_id: first.public_id, title: "First ending")
    expect(video).to include("title" => "First ending")
    VideoFileCleanupJob.perform_now(first.public_id)
    expect(StorageConfigurationService.media_service.exist?("videos/#{first.public_id}/chapters.vtt")).to be(true)
    replacement = mcp_tool(name: "upload_video", **inputs, upload_id: second.public_id, video_id: video.fetch("id"))
    expect(replacement).to include("id" => video.fetch("id"), "position" => 0, "title" => "First ending")
    expect(replacement.dig("chapters", 0, "url")).not_to eq(video.dig("chapters", 0, "url"))
    expect_video_package_purged(first)
    get "/v1/games/#{file.release.game.public_id}.json"
    published = response.parsed_body.fetch("videos").sole
    prefix = "videos/#{second.public_id}/"
    expect(Video.find_by!(public_id: replacement.fetch("id")).storage_key).to eq("#{prefix}chapters.vtt")
    expect(published).to include("id" => video.fetch("id"), "duration" => 3, "chapters" => [
      { "start" => 0, "title" => "First chapter", "url" => StorageConfigurationService.media_url(key: "#{prefix}chapter-001.webm") },
      { "start" => 1.25, "title" => "Second chapter", "url" => StorageConfigurationService.media_url(key: "#{prefix}chapter-002.webm") }
    ])
    expect(published.keys).not_to include("uploader", "sha1", "url")

    mcp_tool(name: "remove_video", video_id: replacement.fetch("id"))
    expect_video_package_purged(second)
  end

  it "refuses to confirm or attach an upload owned by a different login" do
    release = create(:release)
    upload = confirmed_screenshot(uploader: "other-admin")

    expect(mcp_tool(name: "confirm_upload", upload_id: upload.public_id)).to eq("code" => "upload_conflict")
    expect(mcp_tool(name: "upload_screenshot", upload_id: upload.public_id, release_id: release.id, kind: "title",
      licence: "CC BY 4.0")).to eq("code" => "upload_conflict")
    expect(upload.reload.state).to eq("confirmed")
    expect(release.pictures).to be_empty
  end

  {
    "a missing chapter" => ->(files) { files.delete("chapter-002.webm") },
    "an extra chapter" => ->(files) { files["chapter-003.webm"] = files.fetch("chapter-002.webm") },
    "a misnumbered chapter" => ->(files) { files["chapter-003.webm"] = files.delete("chapter-002.webm") },
    "a missing WebVTT file" => ->(files) { files.delete("chapters.vtt") },
    "a chapter with the wrong content type" => ->(files) { files["chapter-002.webm"] = files.fetch("chapters.vtt") }
  }.each do |problem, change_files|
    it "rejects #{problem} during confirmation before copying the package to public storage" do
      files = video_package_files
      change_files.call(files)
      upload = confirmed_upload(kind: "video", files: files)

      expect(upload).to have_attributes(state: "rejected", rejection_reason: "invalid_chapter_files")
      expect(StorageConfigurationService.media_service.exist?("videos/#{upload.public_id}/chapter-001.webm")).to be(false)
    end
  end

  it "rejects a WebVTT file without any cues during confirmation" do
    files = video_package_files.merge("chapters.vtt" => [ "WEBVTT\n\n", "text/vtt" ])
    upload = confirmed_upload(kind: "video", files: files)

    expect(upload).to have_attributes(state: "rejected", rejection_reason: "invalid_chapters")
  end

  it "rejects a staged chapter with bad magic during confirmation" do
    upload = UploadService.create(kind: "video", uploader: admin_username)
    video_package_files.each { |name, (bytes, type)| receive_file(upload: upload, name: name, bytes: bytes, content_type: type) }
    UploadStorageService.path(upload: upload, name: "chapter-002.webm").truncate(0)

    expect(mcp_tool(name: "confirm_upload", upload_id: upload.public_id)).to include("state" => "checking")
    UploadCheckJob.perform_now(upload.id)
    expect(upload.reload).to have_attributes(state: "rejected", rejection_reason: "invalid_chapter_files")
  end

  def expect_video_package_purged(upload)
    storage = StorageConfigurationService.media_service
    prefix = "videos/#{upload.public_id}/"
    keys = video_package_files.keys.map { |name| prefix + name }
    expect(keys.select { |key| storage.exist?(key) }).to eq(keys)
    expect { VideoFileCleanupJob.perform_now(upload.public_id) }.to have_enqueued_job(CdnPurgeJob)
      .with(files: [], prefixes: [ StorageConfigurationService.media_url(key: prefix).delete_prefix("https://") ])
    expect(keys.select { |key| storage.exist?(key) }).to be_empty
  end

  it "updates and orders screenshots by kind, purging the game page" do
    allow(Rails.application.config.x).to receive(:cdn_purge).and_return(true)
    release = create(:release)
    title, other_title, gameplay = %w[title title gameplay].zip([ "\xff\0\0\xff", "\0\xff\0\xff", "\0\0\xff\xff" ]).map do |kind, pixel|
      upload = confirmed_screenshot(bytes: png(pixel: pixel.b))
      mcp_tool(name: "upload_screenshot", upload_id: upload.public_id, release_id: release.id, kind: kind, licence: "CC BY 4.0")
    end
    input = { name: "update_screenshot", picture_id: title.fetch("id") }
    expect(mcp_tool(**input, kind: "gameplay", position: 2, licence: "CC BY-SA 4.0")).to eq("code" => "invalid_input")
    expect(Picture.find(title.fetch("id"))).to have_attributes(kind: "title", position: 0, licence: "CC BY 4.0")
    expect {
      expect(mcp_tool(**input, kind: "gameplay", position: 0, licence: "CC BY-SA 4.0"))
        .to include("id" => title.fetch("id"), "kind" => "gameplay", "position" => 0, "licence" => "CC BY-SA 4.0")
    }.to have_enqueued_job(CdnPurgeJob).with(files: [ CatalogService.game_url(public_id: release.game.public_id) ], prefixes: [])
    expect(Picture.find(other_title.fetch("id")).position).to eq(0)
    expect(Picture.find(gameplay.fetch("id")).position).to eq(1)
    expect(mcp_tool(**input, position: 1)).to include("position" => 1)
    expect(Picture.find(gameplay.fetch("id")).position).to eq(0)
    mcp_tool(name: "remove_screenshot", picture_id: gameplay.fetch("id"))
    expect(mcp_tool(**input, licence: "CC BY 4.0")).to include("position" => 1, "licence" => "CC BY 4.0")
  end
end
