require "rails_helper"
require_relative "../support/screenshot_helpers"
require_relative "../support/video_hls_helpers"

RSpec.describe "Catalog media over MCP", type: :request do
  include ScreenshotHelpers
  include VideoHlsHelpers

  before do
    host! "localhost"
    stub_admin_credentials
  end

  it "publishes pictures for the game, selects the cover and falls back after cover removal" do
    release = create(:release)
    upload = confirmed_screenshot(bytes: png)
    title = mcp_tool(name: "upload_screenshot", upload_id: upload.public_id, release_id: release.id, kind: "title",
      licence: "CC BY 4.0", uploader: "Uploader")
    other_release = create(:release, game: release.game)
    other = confirmed_screenshot(bytes: png(pixel: "\xff\0\0\xff".b))
    picture = mcp_tool(name: "upload_screenshot", upload_id: other.public_id, release_id: other_release.id, kind: "gameplay",
      licence: "CC BY 4.0", uploader: "Uploader")
    game_id = release.game.public_id
    expect(mcp_tool(name: "edit_game", id: game_id, cover_picture_id: picture.fetch("id"), editor: "Editor")
      .dig("cover_picture", "url")).to eq(picture.fetch("url"))
    mcp_tool(name: "remove_screenshot", picture_id: picture.fetch("id"), editor: "Editor")
    get "/v1/games/#{game_id}.json"
    expect(response.parsed_body.dig("cover_picture", "url")).to eq(title.fetch("url"))
    expect(response.parsed_body.fetch("pictures").sole.keys).not_to include("uploader", "release_id")
    expect(response.parsed_body.fetch("releases").size).to eq(2)
  end

  it "publishes and re-encodes a video, keeping its ID and removing its old files" do
    file = create(:catalog_file)
    files = hls_variant_files.to_h { |name, bytes| [ name, [ bytes, hls_content_type(name) ] ] }
    first = confirmed_upload(kind: "video", files: files)
    second = confirmed_upload(kind: "video", files: files)
    inputs = { kind: "playthrough", sha1: file.sha1, uploader: "Uploader" }
    video = mcp_tool(name: "upload_video", **inputs, upload_id: first.public_id, title: "First ending")
    expect(video).to include("title" => "First ending", "chapters" => [ { "start" => 0, "title" => "First chapter" } ])
    replacement = mcp_tool(name: "upload_video", **inputs, upload_id: second.public_id, video_id: video.fetch("id"))
    expect(replacement).to include("id" => video.fetch("id"), "position" => 0, "title" => "First ending")
    expect(replacement.fetch("url")).not_to eq(video.fetch("url"))
    VideoFileCleanupJob.perform_now(first.public_id)
    expect(StorageConfigurationService.media_service.exist?(VideoService.key(public_id: first.public_id, name: "index.m3u8"))).to be(false)
    get "/v1/games/#{file.release.game.public_id}.json"
    expect(response.parsed_body.fetch("videos").sole).to include("id" => video.fetch("id"), "url" => replacement.fetch("url"))
    expect(response.parsed_body.fetch("videos").sole.keys).not_to include("uploader", "sha1")
  end

  it "updates and orders screenshots by kind, purging the game page" do
    allow(Rails.application.config.x).to receive(:cdn_purge).and_return(true)
    release = create(:release)
    title, other_title, gameplay = %w[title title gameplay].zip([ "\xff\0\0\xff", "\0\xff\0\xff", "\0\0\xff\xff" ]).map do |kind, pixel|
      upload = confirmed_screenshot(bytes: png(pixel: pixel.b))
      mcp_tool(name: "upload_screenshot", upload_id: upload.public_id, release_id: release.id, kind: kind, licence: "CC BY 4.0", uploader: "Uploader")
    end
    input = { name: "update_screenshot", picture_id: title.fetch("id"), editor: "Ben" }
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
    mcp_tool(name: "remove_screenshot", picture_id: gameplay.fetch("id"), editor: "Ben")
    expect(mcp_tool(**input, licence: "CC BY 4.0")).to include("position" => 1, "licence" => "CC BY 4.0")
  end

  it "requires an editor to update a screenshot" do
    result = mcp_rpc(method: "tools/call", params: { name: "update_screenshot", arguments: { picture_id: 1, position: 0 } }).fetch("result")
    expect(result).to include("isError" => true, "content" => [ include("text" => "Missing required arguments: editor") ])
  end
end
