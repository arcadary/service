require "rails_helper"
require_relative "../support/mcp_helpers"

RSpec.describe "Videos through MCP", type: :request do
  include McpHelpers

  let(:release) { create(:release) }
  let(:media) { StorageConfigurationService.media_service }

  before do
    host! "localhost"
    stub_admin_credentials
    allow(Rails.application.config.x).to receive(:cdn_purge).and_return(true)
  end

  def connect(source, target, **arguments)
    mcp_tool(name: "connect_videos", source_video_id: source.public_id, target_video_id: target.public_id, **arguments)
  end

  def disconnect(source, target)
    mcp_tool(name: "disconnect_videos", source_video_id: source.public_id, target_video_id: target.public_id)
  end

  def choices(listing, video)
    listing.fetch("videos").find { |entry| entry.fetch("id") == video.public_id }.fetch("next")
  end

  it "lists a release's videos in order with their connections, encodings and the compatibility results they are attached to" do
    entry = create(:video, release: release, title: "First Time Gate preview")
    continuation = create(:video, release: release, title: "Guardia Castle preview")
    create(:video_connection, source_video: entry, target_video: continuation, label: "Continue to Guardia Castle")
    create(:video)
    result = create(:compatibility_result, release: release, videos: [ entry ])

    listed = mcp_tool(name: "list_videos", release_id: release.public_id)
    expect(listed.fetch("release_id")).to eq(release.public_id)
    expect(listed.fetch("videos").map { |video| video.values_at("id", "position", "title", "next", "compatibility_result_ids") }).to eq([
      [ entry.public_id, 0, "First Time Gate preview", [ { "video_id" => continuation.public_id, "label" => "Continue to Guardia Castle" } ], [ result.id ] ],
      [ continuation.public_id, 1, "Guardia Castle preview", [], [] ]
    ])
    expect(listed.dig("videos", 0, "encoding")).to include("id" => entry.encoding.public_id, "source_sha1" => release.sha1, "format" => "ts")
    expect(mcp_tool(name: "list_videos", release_id: "unknown")).to eq("code" => "not_found")
  end

  it "renames a video and moves it, shifting the others, so the release answer leads with the new entry" do
    first, second, third = create_list(:video, 3, release: release)
    moved = mcp_tool(name: "update_video", video_id: third.public_id, title: "Main route preview", position: 0)
    expect(moved.fetch("videos").map { |video| video.values_at("id", "position", "title") }).to eq([
      [ third.public_id, 0, "Main route preview" ], [ first.public_id, 1, "A playthrough" ], [ second.public_id, 2, "A playthrough" ]
    ])
    get "/v1/releases/#{release.sha1}.json"
    expect(response.parsed_body.dig("release", "videos").map { |video| video.fetch("id") }).to eq([ third, first, second ].map(&:public_id))

    expect(mcp_tool(name: "update_video", video_id: first.public_id, position: 3)).to eq("code" => "invalid_input")
    expect(mcp_tool(name: "update_video", video_id: first.public_id, title: "Line\nbreak")).to eq("code" => "invalid_input")
    expect(mcp_tool(name: "update_video", video_id: "unknown", title: "Any")).to eq("code" => "not_found")
  end

  it "connects videos in order, inserting and relabelling, disconnects them, and refreshes the release's ETag each time" do
    source, first, second = create_list(:video, 3, release: release)
    url = "/v1/releases/#{release.sha1}.json"
    get url
    etag = response.headers.fetch("ETag")

    expect(choices(connect(source, second), source)).to eq([ { "video_id" => second.public_id } ])
    get url, headers: { "If-None-Match" => etag }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig("release", "videos", 0, "next")).to eq([ { "video_id" => second.public_id } ])
    etag = response.headers.fetch("ETag")

    expect(choices(connect(source, first, position: 0, label: "Back to the start"), source)).to eq([
      { "video_id" => first.public_id, "label" => "Back to the start" }, { "video_id" => second.public_id }
    ])
    expect(choices(connect(source, second, label: "Go on"), source)).to eq([
      { "video_id" => first.public_id, "label" => "Back to the start" }, { "video_id" => second.public_id, "label" => "Go on" }
    ])
    expect(connect(source, second, position: 2)).to eq("code" => "invalid_input")
    expect(connect(source, first, label: "Line\nbreak")).to eq("code" => "invalid_input")

    expect(choices(disconnect(source, first), source)).to eq([ { "video_id" => second.public_id, "label" => "Go on" } ])
    expect(source.connections.reload.map(&:position)).to eq([ 0 ])
    get url, headers: { "If-None-Match" => etag }
    expect(response).to have_http_status(:ok)
    expect(disconnect(source, first)).to eq("code" => "not_found")
  end

  it "refuses a connection to the video itself, to another release or kind, or one that closes a cycle, naming the reason" do
    first, second, third = create_list(:video, 3, release: release)
    connect(first, second)
    connect(second, third)
    other_kind = create(:video, release: release)
    Video.where(id: other_kind.id).update_all(kind: "trailer")

    expect(connect(first, first)).to eq("code" => "invalid_input", "reason" => "self")
    expect(connect(first, create(:video))).to eq("code" => "invalid_input", "reason" => "other_release")
    expect(connect(first, other_kind)).to eq("code" => "invalid_input", "reason" => "other_kind")
    expect(connect(third, first)).to eq("code" => "invalid_input", "reason" => "cycle")
    expect(connect(second, first)).to eq("code" => "invalid_input", "reason" => "cycle")
    expect(VideoConnection.count).to eq(2)
    tool = mcp_rpc(method: "tools/list").dig("result", "tools").find { |entry| entry.fetch("name") == "connect_videos" }
    expect(tool.dig("outputSchema", "properties", "error", "properties", "reason", "enum")).to eq(%w[other_release other_kind self cycle])
  end

  it "removes a video's connections both ways, closes the gaps and promotes the next video to the entry" do
    entry, middle, last = create_list(:video, 3, release: release)
    connect(entry, middle)
    connect(entry, last)
    connect(middle, last)

    remaining = mcp_tool(name: "remove_video", video_id: middle.public_id).fetch("videos")
    expect(remaining.map { |video| video.values_at("id", "position", "next") }).to eq([
      [ entry.public_id, 0, [ { "video_id" => last.public_id } ] ], [ last.public_id, 1, [] ]
    ])
    expect(VideoConnection.pluck(:source_video_id, :target_video_id, :position)).to eq([ [ entry.id, last.id, 0 ] ])

    expect(mcp_tool(name: "remove_video", video_id: entry.public_id).fetch("videos").map { |video| video.values_at("id", "position") }).to eq([ [ last.public_id, 0 ] ])
    expect(VideoConnection.count).to eq(0)
  end

  it "withdraws a video's encoding from the media bucket, the CDN and the release's public JSON and keeps the results it was attached to" do
    video = create(:video, release: release)
    playlist = VideoService.key(public_id: video.encoding.public_id, name: "index.m3u8")
    media.upload(playlist, StringIO.new("#EXTM3U\n"))
    result = create(:compatibility_result, release: release, videos: [ video ])
    get "/v1/releases/#{release.sha1}.json"
    etag = response.headers.fetch("ETag")
    expect(response.parsed_body.dig("release", "videos", 0, "url")).to end_with(playlist)

    expect { expect(mcp_tool(name: "remove_video", video_id: video.public_id)).to eq("release_id" => release.public_id, "videos" => []) }
      .to have_enqueued_job(CdnPurgeJob).with(files: [], prefixes: [ "media.example/videos/#{video.encoding.public_id}/" ])
    expect(media.exist?(playlist)).to be(false)
    expect(result.reload.videos).to be_empty
    get "/v1/releases/#{release.sha1}.json", headers: { "If-None-Match" => etag }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig("release", "videos")).to eq([])
    expect(mcp_tool(name: "remove_video", video_id: video.public_id)).to eq("code" => "not_found")
  end

  it "keeps the video and purges nothing when its files cannot be deleted" do
    video = create(:video, release: release)
    allow(media).to receive(:delete_prefixed).and_raise(IOError)
    expect { expect(mcp_tool(name: "remove_video", video_id: video.public_id)).to eq("code" => "storage_unavailable") }
      .not_to have_enqueued_job(CdnPurgeJob)
    expect(Video.exists?(video.id)).to be(true)
  end
end
