require "rails_helper"
require "aws-sdk-s3"
require_relative "../support/screenshot_helpers"
require_relative "../support/video_package_helpers"

RSpec.describe "Catalog media over MCP", type: :request do
  include ActiveSupport::Testing::TimeHelpers
  include ActiveJob::TestHelper
  include ScreenshotHelpers
  include VideoPackageHelpers

  before do
    host! "localhost"
    stub_admin_credentials
  end

  it "uses the poster as the cover and falls back to the title screenshot after its removal" do
    release = create(:release)
    upload = confirmed_screenshot(bytes: png)
    title = mcp_tool(name: "upload_screenshot", upload_id: upload.public_id, release_id: release.id, kind: "title",
      licence: "CC BY 4.0")
    create(:release, game: release.game)
    game_id = release.game.public_id
    other = confirmed_screenshot(bytes: png(width: 2, height: 3))
    picture = mcp_tool(name: "upload_screenshot", upload_id: other.public_id, game_id: game_id, kind: "poster", licence: "CC BY 4.0")
    expect(mcp_tool(name: "get_game", id: game_id).dig("cover_picture", "url")).to eq(picture.fetch("url"))
    mcp_tool(name: "remove_screenshot", picture_id: picture.fetch("id"))
    get "/v1/games/#{game_id}.json"
    expect(response.parsed_body.dig("cover_picture", "url")).to eq(title.fetch("url"))
    expect(response.parsed_body.fetch("pictures").sole.keys).not_to include("uploader", "release_id")
    expect(response.body).not_to include(admin_username)
    expect(response.parsed_body.fetch("releases").size).to eq(2)
  end

  it "approves the selected cover by picture ID without changing public media or another picture" do
    release = create(:release)
    screenshot = upload_screenshot(release: release, kind: "title", bytes: red_png)
    cover = upload_screenshot(release: release, kind: "poster", bytes: png(width: 4, height: 6))
    game = release.game
    public_path = "/v1/games/#{game.public_id}.json"

    get public_path
    before_review = response.parsed_body
    etag = response.headers.fetch("ETag")
    expect(before_review.fetch("cover_picture")).not_to have_key("review_status")

    list = { name: "list_screenshots", game_id: game.public_id }
    expect(mcp_tool(**list)).to include(a_hash_including("id" => cover.id, "review_status" => "pending"))
    approval = { name: "approve_screenshot", picture_id: cover.id }
    mcp_rpc(method: "tools/call", params: { name: "approve_screenshot", arguments: { picture_id: cover.id } },
      headers: { "Authorization" => nil })
    expect(response).to have_http_status(:unauthorized)
    expect(cover.reload.review_status).to eq("pending")

    approved = mcp_tool(**approval)
    expect(approved).to include("id" => cover.id, "review_status" => "approved")
    expect(mcp_tool(**approval)).to eq(approved)
    expect(mcp_tool(**list)).to include(approved, a_hash_including("id" => screenshot.id, "review_status" => "pending"))
    expect(mcp_tool(name: "approve_screenshot", picture_id: screenshot.id)).to include("review_status" => "approved")

    get public_path
    expect(response.parsed_body).to eq(before_review)
    expect(response.headers.fetch("ETag")).to eq(etag)
  end

  it "returns not_found for missing pictures and legacy pictures outside the review queue" do
    release = create(:release)
    picture = upload_screenshot(release: release)
    picture.update!(review_status: nil)

    expect(mcp_tool(name: "list_screenshots", game_id: release.game.public_id).sole).to include("review_status" => nil)
    expect(mcp_tool(name: "approve_screenshot", picture_id: picture.id)).to eq("code" => "not_found")
    expect(picture.reload.review_status).to be_nil
    expect(mcp_tool(name: "approve_screenshot", picture_id: picture.id + 1)).to eq("code" => "not_found")
  end

  it "uploads and publishes a WebM package through R2 when no local media directory is configured" do
    allow(ENV).to receive(:fetch).and_call_original
    unset_media_root = Rails::Application::Configuration::Custom.new.local_media_root
    allow(Rails.application.config.x).to receive(:local_media_root).and_return(unset_media_root)
    {
      "R2_PUBLIC_BUCKET" => "test-media", "R2_ENDPOINT" => "https://r2.example",
      "R2_ACCESS_KEY_ID" => "test-key", "R2_SECRET_ACCESS_KEY" => "test-secret"
    }.each do |key, value|
      allow(ENV).to receive(:[]).with(key).and_return(value)
      allow(ENV).to receive(:fetch).with(key).and_return(value)
    end
    s3 = Aws::S3::Client.new(stub_responses: true)
    allow(Aws::S3::Client).to receive(:new).and_return(s3)

    file = create(:catalog_file)
    package = video_package_files
    upload_id = upload_video_package(package)

    prefix = "videos/#{upload_id}/"
    writes = s3.api_requests.map { |request| [ request.fetch(:operation_name), *request.fetch(:params).values_at(:bucket, :key, :content_type) ] }
    expect(writes).to match_array(package.map { |name, (_, content_type)| [ :put_object, "test-media", prefix + name, content_type ] })

    video = mcp_tool(name: "upload_video", upload_id: upload_id, sha1: file.sha1, kind: "playthrough", title: "First ending")
    get "/v1/games/#{file.release.game.public_id}.json"
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch("videos").sole).to include(
      "id" => video.fetch("id"), "title" => "First ending", "is_sample" => false, "chapters" => [
        { "start" => 0, "title" => "First chapter", "url" => "https://media.example/#{prefix}chapter-001.webm" },
        { "start" => 1.25, "title" => "Second chapter", "url" => "https://media.example/#{prefix}chapter-002.webm" }
      ]
    )
  end

  %w[ps1 amiga].each do |system|
    it "publishes #{system} media from a registered disk image" do
      file = create(:catalog_file, release: create(:release, system: system, kickstart: system == "amiga" ? "a500-1.3" : nil))
      release = file.release
      screenshot = confirmed_screenshot(bytes: png(width: 640, height: 480))
      picture = mcp_tool(name: "upload_screenshot", upload_id: screenshot.public_id, release_id: release.id,
        kind: "gameplay", licence: "CC BY 4.0")
      expect(picture).to include("release_id" => release.id)
      video_upload = upload_video_package(video_package_files)
      video = mcp_tool(name: "upload_video", upload_id: video_upload, sha1: file.sha1, kind: "playthrough", title: "Disk game run")

      get "/v1/games/#{release.game.public_id}.json"
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.fetch("pictures").sole).to include("system" => system,
        "width" => 640, "height" => 480, "url" => picture.fetch("url"))
      expect(response.parsed_body.fetch("videos").sole).to include("system" => system, "id" => video.fetch("id"),
        "title" => "Disk game run")
      expect(response.parsed_body.fetch("releases").sole.fetch("recorded_video_ids")).to eq([ video.fetch("id") ])
    end
  end

  it "allows one video per system even when two systems share the game" do
    game = create(:game)
    %w[nes snes].each do |system|
      file = create(:catalog_file, release: create(:release, game: game, system: system))
      upload = confirmed_upload(kind: "video", files: video_package_files)
      expect(mcp_tool(name: "upload_video", sha1: file.sha1, kind: "playthrough", upload_id: upload.public_id, title: "Run"))
        .to include("system" => system, "position" => 0)
    end
    expect(game.videos.count).to eq(2)
  end

  it "publishes and re-encodes a video, keeping its ID and removing its old files" do
    allow(Rails.application.config.x).to receive(:cdn_purge).and_return(true)
    file = create(:catalog_file)
    files = video_package_files
    first = confirmed_upload(kind: "video", files: files)
    second = confirmed_upload(kind: "video", files: files)
    inputs = { kind: "playthrough", sha1: file.sha1 }
    video = mcp_tool(name: "upload_video", **inputs, upload_id: first.public_id, title: "First ending", is_sample: true)
    expect(video).to include("title" => "First ending", "is_sample" => true)
    VideoFileCleanupJob.perform_now(first.public_id)
    expect(StorageConfigurationService.media_service.exist?("videos/#{first.public_id}/chapters.vtt")).to be(true)
    other = create(:catalog_file, release: create(:release, game: file.release.game, system: file.release.system))
    expect(mcp_tool(name: "upload_video", **inputs, sha1: other.sha1, upload_id: second.public_id, title: "Another run"))
      .to eq("code" => "video_already_exists")
    expect(second.reload.state).to eq("confirmed")
    expect(file.release.game.videos.sole.upload).to eq(first)
    replacement = mcp_tool(name: "upload_video", **inputs, upload_id: second.public_id, video_id: video.fetch("id"))
    expect(replacement).to include("id" => video.fetch("id"), "position" => 0, "title" => "First ending", "is_sample" => true)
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

    expect(published.fetch("is_sample")).to be(true)
    etag = response.headers.fetch("ETag")
    game_id = file.release.game.public_id
    expect {
      updated = mcp_tool(name: "update_video", video_id: replacement.fetch("id"), is_sample: false)
      expect(updated).to include("id" => video.fetch("id"), "is_sample" => false)
    }.to have_enqueued_job(CdnPurgeJob).with(files: [ CatalogService.game_url(public_id: game_id) ], prefixes: [])
    get "/v1/games/#{game_id}.json", headers: { "If-None-Match" => etag }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch("videos").sole).to eq(published.merge("is_sample" => false))

    mcp_tool(name: "remove_video", video_id: replacement.fetch("id"))
    expect_video_package_purged(second)
  end

  it "refreshes a cached game document on each replacement, including a return to the original cut" do
    allow(Rails.application.config.x).to receive(:cdn_purge).and_return(true)
    file = create(:catalog_file)
    game_id = file.release.game.public_id
    route = "/v1/games/#{game_id}.json"
    original = video_package_files
    merged = {
      "chapters.vtt" => [ "WEBVTT\n\n00:00:00.000 --> 00:00:02.500\nMerged\n", "text/vtt" ],
      "chapter-001.webm" => original.fetch("chapter-001.webm")
    }
    video_id = nil
    previous = nil

    second = Time.current.change(usec: 0) + 1.second
    [ original, merged, original ].each_with_index do |package, index|
      travel_to(second.change(usec: index), with_usec: true)
      get route
      etag = response.headers.fetch("ETag")
      upload_id = upload_video_package(package)
      generation = GameCachePurge.find_by(game_id: game_id)&.generation

      target = video_id ? { video_id: video_id } : { title: "Complete playthrough" }
      expect {
        video = mcp_tool(name: "upload_video", upload_id: upload_id, sha1: file.sha1, kind: "playthrough", **target)
        video_id ||= video.fetch("id")
      }.to have_enqueued_job(CdnPurgeJob).with(files: [ CatalogService.game_url(public_id: game_id) ], prefixes: [])
      expect(GameCachePurge.find_by!(game_id: game_id).generation).not_to eq(generation)

      get route, headers: { "If-None-Match" => etag }
      expect(response).to have_http_status(:ok)
      expect(response.headers.fetch("ETag")).not_to eq(etag)
      published = response.parsed_body.fetch("videos").sole
      expect(published.fetch("id")).to eq(video_id)
      chapters = published.fetch("chapters")
      expect(chapters.pluck("title")).to eq(package == merged ? [ "Merged" ] : [ "First chapter", "Second chapter" ])
      keys = package.keys.map { |name| "videos/#{upload_id}/#{name}" }
      expect(chapters.pluck("url")).to eq(keys.drop(1).map { |key| StorageConfigurationService.media_url(key: key) })
      get route
      expect(response.parsed_body.fetch("videos")).to eq([ published ])

      get route, headers: { "If-None-Match" => response.headers.fetch("ETag") }
      expect(response).to have_http_status(:not_modified)

      perform_enqueued_jobs(only: VideoFileCleanupJob)
      storage = StorageConfigurationService.media_service
      expect(keys.all? { |key| storage.exist?(key) }).to be(true)
      expect(previous.none? { |key| storage.exist?(key) }).to be(true) if previous
      previous = keys
    end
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

  def upload_video_package(package)
    upload_id = mcp_tool(name: "request_upload", type: "video").fetch("upload_id")
    package.each do |name, (bytes, content_type)|
      put_upload_file("/v1/uploads/#{upload_id}/files/#{name}", bytes: bytes, content_type: content_type)
      expect(response).to have_http_status(:ok)
    end

    expect(mcp_tool(name: "confirm_upload", upload_id: upload_id)).to include("state" => "checking")
    perform_enqueued_jobs(only: UploadCheckJob)
    expect(mcp_tool(name: "confirm_upload", upload_id: upload_id)).to include("state" => "confirmed")

    upload_id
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

  it "publishes one poster and one landscape per game in a fitting orientation" do
    release = create(:release)
    game_id = release.game.public_id
    attach = lambda do |kind, width, height, target = { game_id: game_id }|
      upload = confirmed_screenshot(bytes: png(width: width, height: height))
      mcp_tool(name: "upload_screenshot", upload_id: upload.public_id, **target, kind: kind, licence: "CC BY 4.0")
    end

    expect(attach.call("poster", 16, 9)).to eq("code" => "invalid_input")
    expect(attach.call("poster", 2, 3, { release_id: release.id })).to eq("code" => "invalid_input")
    expect(attach.call("title", 2, 3)).to eq("code" => "invalid_input")
    expect(attach.call("poster", 2, 3)).to include("kind" => "poster", "position" => 0, "system" => nil, "release_id" => nil)
    expect(attach.call("landscape", 16, 9)).to include("kind" => "landscape", "position" => 0)
    expect(attach.call("poster", 4, 6)).to include("width" => 4)
    expect(release.game.pictures.pluck(:kind, :width)).to eq([ [ "landscape", 16 ], [ "poster", 4 ] ])

    portrait = attach.call("gameplay", 6, 9, { release_id: release.id })
    move = { name: "update_screenshot", picture_id: portrait.fetch("id"), kind: "poster" }
    expect(mcp_tool(**move)).to eq("code" => "invalid_input")
    mcp_tool(name: "remove_screenshot", picture_id: release.game.cover.id)
    expect(mcp_tool(**move)).to include("kind" => "poster", "position" => 0, "system" => nil, "release_id" => nil)
  end

  it "publishes JPEG artwork as WebP while title and gameplay screenshots stay small PNGs" do
    release = create(:release)
    attach = lambda do |kind, bytes, content_type = "image/png"|
      upload = confirmed_screenshot(bytes: bytes, content_type: content_type)
      mcp_tool(name: "upload_screenshot", upload_id: upload.public_id, kind: kind,
        **(Picture::ARTWORK_KINDS.include?(kind) ? { game_id: release.game.public_id } : { release_id: release.id }), licence: "CC BY 4.0")
    end
    storage = StorageConfigurationService.media_service
    allow(StorageConfigurationService).to receive(:media_service).and_return(storage)
    expect(storage).to receive(:upload).with(end_with(".webp"), anything, content_type: "image/webp").once.and_call_original

    landscape = attach.call("landscape", jpeg(width: 1920, height: 1080), "image/jpeg")
    expect(landscape).to include("kind" => "landscape", "width" => 1920, "height" => 1080)
    expect(attach.call("poster", png(width: 1281, height: 1920))).to eq("code" => "upload_rejected")
    expect(attach.call("title", jpeg(width: 4, height: 3), "image/jpeg")).to eq("code" => "invalid_input")
    expect(attach.call("title", png(chunks: [ png_chunk("tEXt", "a" * Picture::SCREENSHOT_BYTES) ]))).to eq("code" => "invalid_input")
    expect(mcp_tool(name: "update_screenshot", picture_id: landscape.fetch("id"), kind: "gameplay")).to eq("code" => "invalid_input")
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
