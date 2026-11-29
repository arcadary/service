require "rails_helper"
require_relative "../support/screenshot_helpers"
require_relative "../support/video_hls_helpers"

RSpec.describe "Uploads through MCP", type: :request do
  include ScreenshotHelpers
  include VideoHlsHelpers
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  let(:release) { create(:release, system: "gb") }
  let(:capture) { { tool: "synthetic-capture", version: "1", captured_at: "2026-11-28T12:00:00+01:00" } }
  let(:video_arguments) { { release_id: release.public_id, kind: "playthrough", source_sha1: release.sha1, capture: capture } }

  before do
    host! "localhost"
    stub_admin_credentials
    allow(Rails.application.config.x).to receive(:cdn_purge).and_return(true)
  end

  def upload(type:, files:)
    requested = mcp_tool(name: "request_upload", type: type)
    files.each do |name, bytes|
      put_upload_file(URI.join(requested.fetch("upload_url"), name).path, bytes: bytes,
        content_type: type == "screenshot" ? "image/png" : hls_content_type(name))
      expect(response).to have_http_status(:ok)
    end
    requested.fetch("upload_id")
  end

  def confirm(upload_id)
    perform_enqueued_jobs { mcp_tool(name: "confirm_upload", upload_id: upload_id) }
  end

  def confirmed_video(files: hls_files)
    upload_id = upload(type: "video", files: files)
    confirm(upload_id)
    upload_id
  end

  it "uploads a screenshot over HTTP, confirms it and shows it on the release from the media host" do
    requested = mcp_tool(name: "request_upload", type: "screenshot")
    expect(requested.fetch("upload_url")).to eq("http://localhost/v1/uploads/#{requested.fetch("upload_id")}/files/")
    upload_id = upload(type: "screenshot", files: { "title.png" => png })
    expect(mcp_tool(name: "confirm_upload", upload_id: upload_id).fetch("state")).to eq("checking")
    perform_enqueued_jobs
    expect(confirm(upload_id)).to include("state" => "confirmed", "files" => [ include("name" => "title.png") ])

    created = mcp_tool(name: "upload_screenshot", upload_id: upload_id, release_id: release.public_id, kind: "title")
    url = created.dig("screenshot", "url")
    expect(url).to match(%r{\Ahttps://media\.example/screenshots/[0-9a-f]{64}\.png\z})
    expect(Screenshot.sole.blob.service_name).to eq("test_media")
    get "/v1/releases/#{release.sha1}.json"
    expect(response.parsed_body.dig("release", "screenshots", 0, "url")).to eq(url)
    expect(StorageConfigurationService.uploads_root.join(upload_id)).not_to exist
    expect(mcp_tool(name: "upload_screenshot", upload_id: upload_id, release_id: release.public_id, kind: "title")).to eq("code" => "upload_conflict")
  end

  it "copies a confirmed HLS package to the media host and links it from the release once it is a video" do
    media = StorageConfigurationService.media_service
    allow(media).to receive(:upload).and_call_original
    upload_id = upload(type: "video", files: hls_variant_files)
    expect(confirm(upload_id).fetch("state")).to eq("confirmed")
    expect(media.download(VideoService.key(public_id: upload_id, name: "low/index.m3u8"))).to eq(hls_variant_files.fetch("low/index.m3u8").b)
    { "index.m3u8" => "application/vnd.apple.mpegurl", "low/segment.ts" => "video/mp2t", "chapters.vtt" => "text/vtt" }.each do |name, content_type|
      expect(media).to have_received(:upload).with(VideoService.key(public_id: upload_id, name: name), anything, hash_including(content_type: content_type))
    end
    get "/v1/releases/#{release.sha1}.json"
    expect(response.parsed_body.dig("release", "videos")).to eq([])

    created = mcp_tool(name: "upload_video", upload_id: upload_id, release_id: release.public_id, kind: "playthrough", source_sha1: release.sha1,
      capture: capture, title: "Whole game")
    video = Video.sole
    published = { "id" => video.public_id, "kind" => "playthrough", "title" => "Whole game", "url" => "https://media.example/videos/#{upload_id}/index.m3u8",
                  "duration" => 2.5, "chapters" => [ { "start" => 0.0, "end" => 2.5, "title" => "First chapter" } ] }
    expect(video.public_id).not_to eq(upload_id)
    expect(created).to include("release_id" => release.public_id, "video" => include(published.merge("position" => 0, "next" => [],
      "encoding" => include("id" => upload_id, "format" => "ts", "audio" => true, "files" => 6))))
    expect(video.encoding.capture).to include("captured_at" => "2026-11-28T11:00:00.000000Z")
    expect(StorageConfigurationService.uploads_root.join(upload_id)).not_to exist
    get "/v1/releases/#{release.sha1}.json"
    expect(response.parsed_body.dig("release", "videos")).to eq([ published ])
    expect(response.body).not_to include("synthetic-capture", "synthetic-admin")
  end

  it "publishes a single-file fragmented MP4 package with video/mp4 objects and refuses a file that is not MP4" do
    media = StorageConfigurationService.media_service
    allow(media).to receive(:upload).and_call_original
    upload_id = upload(type: "video", files: hls_fmp4_files)
    put_upload_file("/v1/uploads/#{upload_id}/files/other.mp4", bytes: "not an MP4 box", content_type: "video/mp4")
    expect(response).to have_http_status(:unprocessable_content)
    expect(confirm(upload_id).fetch("state")).to eq("confirmed")

    created = mcp_tool(name: "upload_video", upload_id: upload_id, **video_arguments, title: "Whole game")
    expect(created.fetch("video")).to include("duration" => 2.5, "encoding" => include("format" => "fmp4", "audio" => nil, "files" => 2))
    expect(media).to have_received(:upload).with(VideoService.key(public_id: upload_id, name: "index.mp4"), anything, hash_including(content_type: "video/mp4"))
    expect(media).to have_received(:upload).with(VideoService.key(public_id: upload_id, name: "index.m3u8"), anything, hash_including(content_type: "application/vnd.apple.mpegurl"))
  end

  it "takes a fragmented MP4 media file larger than one part in parts and confirms the single-file package" do
    stub_const("Upload::PART_BYTES", 64)
    requested = mcp_tool(name: "request_upload", type: "video")
    files = hls_fmp4_files.transform_values(&:b)
    expect(files.fetch("index.mp4").bytesize).to be > 3 * 64
    files.each do |name, bytes|
      (0...bytes.bytesize).step(64).map { |first| first..[ first + 63, bytes.bytesize - 1 ].min }.each do |range|
        put_upload_file(URI.join(requested.fetch("upload_url"), name).path, bytes: bytes[range], content_type: hls_content_type(name),
          headers: { "Content-Range" => "bytes #{range.begin}-#{range.end}/#{bytes.bytesize}" })
        expect(response).to have_http_status(:ok)
      end
    end

    confirmed = confirm(requested.fetch("upload_id"))
    expect(confirmed).to include("state" => "confirmed")
    expect(confirmed.fetch("files")).to include(include("name" => "index.mp4", "complete" => true, "sha256" => Digest::SHA256.hexdigest(files.fetch("index.mp4"))))
  end

  it "replaces a video's encoding by video_id, keeping its id, place, connections and evidence, and deletes and purges the old encoding" do
    first = confirmed_video
    video_id = mcp_tool(name: "upload_video", upload_id: first, **video_arguments, title: "First Time Gate preview").dig("video", "id")
    video = Video.find_by!(public_id: video_id)
    continuation = create(:video, release: release)
    create(:video_connection, source_video: video, target_video: continuation, label: "Continue")
    result = create(:compatibility_result, release: release, videos: [ video ])
    second = confirmed_video(files: hls_fmp4_files)

    replaced = nil
    expect { replaced = mcp_tool(name: "upload_video", upload_id: second, **video_arguments, video_id: video_id).fetch("video") }
      .to have_enqueued_job(CdnPurgeJob).with(files: [], prefixes: [ "media.example/videos/#{first}/" ])
    expect(replaced).to include("id" => video_id, "title" => "First Time Gate preview", "position" => 0, "url" => "https://media.example/videos/#{second}/index.m3u8",
      "next" => [ { "video_id" => continuation.public_id, "label" => "Continue" } ], "compatibility_result_ids" => [ result.id ])
    expect(release.videos.reload.map(&:public_id)).to eq([ video_id, continuation.public_id ])
    expect(VideoEncoding.exists?(public_id: first)).to be(false)
    expect(StorageConfigurationService.media_service.exist?(VideoService.key(public_id: first, name: "index.m3u8"))).to be(false)
    expect(mcp_tool(name: "get_compatibility", release_id: release.public_id).dig("history", "items", 0, "video_ids")).to eq([ video_id ])

    retitled = mcp_tool(name: "upload_video", upload_id: confirmed_video, **video_arguments, video_id: video_id, title: "Main route preview")
    expect(retitled.fetch("video")).to include("id" => video_id, "title" => "Main route preview", "position" => 0)
  end

  it "adds videos after the last one up to the limit, requires a title for a new one and replaces only the release's own videos" do
    create_list(:video, Video::LIMIT - 1, release: release)
    upload_id = confirmed_video
    arguments = video_arguments.merge(upload_id: upload_id)
    expect(mcp_tool(name: "upload_video", **arguments)).to eq("code" => "invalid_input")
    expect(mcp_tool(name: "upload_video", **arguments, title: "Line\nbreak")).to eq("code" => "invalid_input")
    expect(mcp_tool(name: "upload_video", **arguments, title: "x" * 101)).to eq("code" => "invalid_input")
    expect(mcp_tool(name: "upload_video", **arguments, video_id: create(:video).public_id)).to eq("code" => "target_mismatch")
    expect(mcp_tool(name: "upload_video", **arguments, video_id: "unknown")).to eq("code" => "not_found")
    expect(mcp_tool(name: "upload_video", **arguments, title: "Eighth clip").dig("video", "position")).to eq(Video::LIMIT - 1)

    another = confirmed_video
    expect(mcp_tool(name: "upload_video", upload_id: another, **video_arguments, title: "Ninth clip")).to eq("code" => "video_limit_reached")
    entry = release.videos.first
    expect(mcp_tool(name: "upload_video", upload_id: another, **video_arguments, video_id: entry.public_id).dig("video", "id")).to eq(entry.public_id)
    expect(release.videos.count).to eq(Video::LIMIT)
  end

  it "keeps the release's chapters within one budget of cues, leaving out the encoding being replaced" do
    chapters = Array.new(Video::CHAPTER_CUES) { |index| { "start" => index.to_f, "end" => index + 1.0, "title" => "Chapter #{index + 1}" } }
    full = create(:video, release: release, media: { "format" => "ts", "audio" => true, "duration" => 300.0, "chapters" => chapters })
    upload_id = confirmed_video(files: hls_variant_files)

    expect(mcp_tool(name: "upload_video", upload_id: upload_id, **video_arguments, title: "Second clip")).to eq("code" => "chapter_budget_exceeded")
    expect(mcp_tool(name: "upload_video", upload_id: upload_id, **video_arguments, video_id: full.public_id).dig("video", "chapters").size).to eq(1)
  end

  it "keeps the release's chapters within one budget of chapters.vtt bytes" do
    stored = { "name" => "chapters.vtt", "byte_size" => Video::CHAPTER_BYTES - 16, "sha256" => "0" * 64, "content_type" => "text/vtt" }
    create(:video, release: release, files: [ stored ], media: { "format" => "ts", "audio" => true, "duration" => 2.5,
      "chapters" => [ { "start" => 0.0, "end" => 2.5, "title" => "Whole clip" } ] })
    upload_id = confirmed_video(files: hls_variant_files)

    expect(mcp_tool(name: "upload_video", upload_id: upload_id, **video_arguments, title: "Second clip")).to eq("code" => "chapter_budget_exceeded")
    expect(mcp_tool(name: "upload_video", upload_id: confirmed_video, **video_arguments, title: "Clip without chapters").dig("video", "chapters")).to eq([])
  end

  it "rejects a package whose playlists and segments disagree and goes back to receiving when storing fails" do
    rejected = upload(type: "video", files: hls_files.except("segment.ts"))
    expect(confirm(rejected)).to include("state" => "rejected", "rejection_reason" => "invalid_hls")
    expect(mcp_tool(name: "confirm_upload", upload_id: rejected).fetch("state")).to eq("rejected")
    expect(StorageConfigurationService.uploads_root.join(rejected)).not_to exist

    retried = upload(type: "video", files: hls_files)
    allow(StorageConfigurationService.media_service).to receive(:upload).and_raise(IOError)
    expect(confirm(retried)).to eq("code" => "storage_unavailable")
    expect(Upload.find_by!(public_id: retried).state).to eq("receiving")
    expect(mcp_tool(name: "confirm_upload", upload_id: retried).fetch("state")).to eq("checking")
  end

  it "keeps the previous encoding, files and evidence attachments when the database replacement fails" do
    first = confirmed_video
    video = VideoService.create(upload_id: first, verifier: "synthetic-admin", **video_arguments, title: "Whole game")
    result = create(:compatibility_result, release: release, videos: [ video ])
    second = confirmed_video(files: hls_fmp4_files)
    allow(VideoEncoding).to receive(:create!).and_raise(ActiveRecord::RecordNotUnique)

    expect { VideoService.create(upload_id: second, verifier: "synthetic-admin", **video_arguments, video_id: video.public_id) }.to raise_error(ActiveRecord::RecordNotUnique)

    expect(video.reload.encoding.public_id).to eq(first)
    expect(result.reload.videos.map(&:public_id)).to eq([ video.public_id ])
    expect(StorageConfigurationService.media_service.exist?(VideoService.key(public_id: first, name: "index.m3u8"))).to be(true)
    expect(Upload.find_by!(public_id: second).state).to eq("confirmed")
  end

  it "keeps the new publication and retries deletion, purging only once it succeeds, when the replaced encoding's storage is unavailable" do
    first = confirmed_video
    video_id = mcp_tool(name: "upload_video", upload_id: first, **video_arguments, title: "Whole game").dig("video", "id")
    second = confirmed_video(files: hls_fmp4_files)
    media = StorageConfigurationService.media_service
    allow(media).to receive(:delete_prefixed).and_raise(IOError)

    expect do
      expect(mcp_tool(name: "upload_video", upload_id: second, **video_arguments, video_id: video_id).dig("video", "encoding", "id")).to eq(second)
    end.to have_enqueued_job(VideoFileCleanupJob).with(first).and have_enqueued_job(CdnPurgeJob).exactly(0).times
    expect(release.videos.reload.map { |video| video.encoding.public_id }).to eq([ second ])
    expect(Upload.find_by!(public_id: second).state).to eq("used")

    allow(media).to receive(:delete_prefixed).and_call_original
    expect { perform_enqueued_jobs(only: VideoFileCleanupJob) }.to have_enqueued_job(CdnPurgeJob).with(files: [], prefixes: [ "media.example/videos/#{first}/" ])
    expect(media.exist?(VideoService.key(public_id: first, name: "index.m3u8"))).to be(false)
    expect(media.exist?(VideoService.key(public_id: second, name: "index.m3u8"))).to be(true)
  end

  it "attaches a video only to the release's own media unless the admin's verification explains the difference" do
    upload_id = confirmed_video
    padded = "f" * 40
    arguments = video_arguments.merge(upload_id: upload_id, source_sha1: padded, title: "Whole game")
    expect(mcp_tool(name: "upload_video", **arguments)).to eq("code" => "target_mismatch")
    expect(mcp_tool(name: "upload_video", **arguments, kind: "trailer")).to eq("code" => "invalid_input")

    verification = { source_sha1: padded, payload_sha1: release.sha1, relationship: "trailing_padding", removed_bytes: 127,
      method: "byte comparison", result: "success", verifier: "synthetic-admin", verified_at: "2026-11-28T12:00:00Z",
      evidence: "#{padded} is #{release.sha1} with 127 trailing bytes" }
    expect(mcp_tool(name: "upload_video", **arguments, verification: verification.merge(verifier: "someone")).fetch("code")).to eq("invalid_input")
    expect(mcp_tool(name: "upload_video", **arguments, verification: verification.except(:removed_bytes)).fetch("code")).to eq("invalid_input")
    expect(mcp_tool(name: "upload_video", **arguments, verification: verification).dig("video", "encoding", "source_sha1")).to eq(padded)
    expect(VideoEncoding.sole.verification).to include("removed_bytes" => 127, "verified_at" => "2026-11-28T12:00:00.000000Z")
  end

  it "refuses uploads until storage is configured and expires an upload after 24 hours" do
    allow(Rails.application.config.active_storage).to receive(:service).and_return(nil)
    expect(mcp_tool(name: "request_upload", type: "screenshot")).to eq("code" => "uploads_disabled")
    allow(Rails.application.config.active_storage).to receive(:service).and_call_original
    upload_id = upload(type: "screenshot", files: { "title.png" => png })
    travel 25.hours
    expect(mcp_tool(name: "confirm_upload", upload_id: upload_id)).to eq("code" => "upload_expired")
  end
end
