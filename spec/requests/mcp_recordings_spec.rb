require "rails_helper"
require_relative "../support/recording_helpers"

RSpec.describe "Playthrough recordings over MCP", type: :request do
  include ActiveJob::TestHelper
  include RecordingHelpers

  before do
    host! "localhost"
    stub_admin_credentials
  end

  def stage_recording(source)
    upload_id = mcp_tool(name: "request_upload", type: "recording").fetch("upload_id")
    put_upload_file("/v1/uploads/#{upload_id}/files/recording.json", bytes: JSON.generate(source), content_type: "application/json")
    expect(response).to have_http_status(:ok)
    expect(mcp_tool(name: "confirm_upload", upload_id: upload_id)).to include("state" => "checking")
    perform_enqueued_jobs(only: UploadCheckJob)
    upload_id
  end

  it "publishes a recording for a video and release, replaces it under a new ID and removes it" do
    file = create(:catalog_file)
    video = published_video(file: file)
    game_route = "/v1/games/#{file.release.game.public_id}.json"
    get game_route
    etag = response.headers.fetch("ETag")
    attach = { name: "upload_recording", video_id: video.public_id, sha1: file.sha1 }

    first = mcp_tool(**attach, upload_id: stage_recording(recording_source))
    expect(first).to eq("id" => first.fetch("id"), "release_id" => file.release_id, "sha1" => file.sha1, "core_version" => "0.9.9", "frames" => 12)
    expect(mcp_tool(name: "list_videos", game_id: file.release.game.public_id).sole.fetch("recordings")).to eq([ first ])
    get "/v1/recordings/#{first.fetch("id")}.json"
    expect(response.parsed_body).to eq(recording_document.merge("id" => first.fetch("id"), "video_id" => video.public_id))
    get game_route, headers: { "If-None-Match" => etag }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig("releases", 0, "recordings")).to eq([ { "id" => first.fetch("id"), "video_id" => video.public_id } ])

    longer = recording_source.fetch("chapters") + [ { "runs" => [ [ 1, 8 ] ], "pictureSha1" => "4" * 40 } ]
    second = mcp_tool(**attach, upload_id: stage_recording(recording_source(chapters: longer)))
    expect(second).to include("frames" => 20)
    expect(second.fetch("id")).not_to eq(first.fetch("id"))
    get "/v1/recordings/#{first.fetch("id")}.json"
    expect(response).to have_http_status(:not_found)
    get game_route
    expect(response.parsed_body.dig("releases", 0, "recordings").pluck("id")).to eq([ second.fetch("id") ])

    expect(mcp_tool(name: "remove_recording", recording_id: second.fetch("id"))).to eq(second)
    get game_route
    expect(response.parsed_body.dig("releases", 0, "recordings")).to eq([])
    expect(mcp_tool(name: "remove_recording", recording_id: second.fetch("id"))).to eq("code" => "not_found")
  end

  it "stages a recording without media storage and rejects one the launcher could not replay" do
    allow(Rails.application.config.x).to receive(:media_base_url).and_return(nil)
    expect(mcp_tool(name: "request_upload", type: "screenshot")).to eq("code" => "uploads_disabled")

    upload_id = stage_recording(recording_source(options: { "mesen_overclock" => "enabled" }))
    expect(mcp_tool(name: "confirm_upload", upload_id: upload_id)).to include("state" => "rejected", "rejection_reason" => "unsupported_options")
    upload_id = stage_recording(recording_source(videoStart: 4))
    expect(mcp_tool(name: "confirm_upload", upload_id: upload_id)).to include("state" => "rejected", "rejection_reason" => "invalid_video_start")
  end

  it "keeps a confirmed recording when the file belongs to another game than the video" do
    video = published_video(file: create(:catalog_file))
    upload_id = stage_recording(recording_source)

    expect(mcp_tool(name: "upload_recording", upload_id: upload_id, video_id: video.public_id, sha1: create(:catalog_file).sha1))
      .to eq("code" => "target_mismatch")
    expect(mcp_tool(name: "confirm_upload", upload_id: upload_id)).to include("state" => "confirmed")
    expect(Recording.count).to eq(0)
  end

  it "does not attach a valid Mesen recording to an Atari 7800 video" do
    file = create(:catalog_file, release: create(:release, system: "atari7800"))
    video = published_video(file: file)
    upload_id = stage_recording(recording_source)

    expect(mcp_tool(name: "upload_recording", upload_id: upload_id, video_id: video.public_id, sha1: file.sha1))
      .to eq("code" => "target_mismatch")
    expect(mcp_tool(name: "confirm_upload", upload_id: upload_id)).to include("state" => "confirmed")
    expect(video.recordings).to be_empty
  end

  [
    [ "atari2600", "tia", "20+6ae5bf9" ],
    [ "atari7800", "ProSystem", "1.3e 8a88014" ],
    [ "snes", "bsnes", "115" ],
    [ "gb", "SameBoy", "1.0.5+ea667ad" ],
    [ "gbc", "SameBoy", "1.0.5+ea667ad" ],
    [ "c64", "VICE x64sc", "3.10 1aee376" ]
  ].each do |system, core, version|
    it "publishes #{core} inputs only on the matching #{system} release and video" do
      game = create(:game)
      other_system = system == "gbc" ? "gb" : "nes"
      other_file = create(:catalog_file, release: create(:release, game: game, system: other_system))
      file = create(:catalog_file, release: create(:release, game: game, system: system))
      other_video = published_video(file: other_file)
      video = published_video(file: file)
      options = { "sameboy_model" => "Game Boy Color" } if system == "gbc"
      source = recording_source(system: system, coreName: core, coreVersion: version, options: options)
      document = recording_document.merge("core" => { "name" => core, "version" => version })
      if system == "c64"
        source.merge!("options" => { "vice_joyport" => "1", "vice_c64_model" => "C64 NTSC" }, "startKey" => "F1", "selectKey" => "Space",
          "buttonActions" => { "y" => "run_stop" })
        document["input_overrides"] = { "joystick_port" => "port_1", "video_standard" => "ntsc", "start_key" => "f1", "select_key" => "space",
          "y_action" => "run_stop" }
      end
      upload_id = stage_recording(source)

      expect(mcp_tool(name: "upload_recording", upload_id: upload_id, video_id: other_video.public_id, sha1: other_file.sha1))
        .to eq("code" => "target_mismatch")
      expect(mcp_tool(name: "confirm_upload", upload_id: upload_id)).to include("state" => "confirmed")
      expect(other_video.recordings).to be_empty

      published = mcp_tool(name: "upload_recording", upload_id: upload_id, video_id: video.public_id, sha1: file.sha1)
      expect(published).to include("release_id" => file.release_id, "sha1" => file.sha1, "core_version" => version)
      get "/v1/recordings/#{published.fetch("id")}.json"
      expect(response.parsed_body).to eq(document.merge("id" => published.fetch("id"), "video_id" => video.public_id))
      get "/v1/games/#{game.public_id}.json"
      releases = response.parsed_body.fetch("releases").index_by { |release| release.fetch("system") }
      expect(releases.fetch(other_system).fetch("recordings")).to eq([])
      expect(releases.fetch(system).fetch("recordings")).to eq([ { "id" => published.fetch("id"), "video_id" => video.public_id } ])
    end
  end

  it "rejects a timeline whose duration differs from the video without replacing the recording" do
    file = create(:catalog_file, release: create(:release, system: "n64"))
    video = published_video(file: file)
    source = recording_source(system: "n64", coreName: "Mupen64Plus-Next", chapters: [
      { "runs" => [ [ 0, 3, 0, 0, 0, 0 ] ], "pictureSha1" => "1" * 40 },
      { "runs" => [ [ 0, 300, 0, 0, 0, 0 ] ], "pictureSha1" => "2" * 40 }
    ])
    attach = { name: "upload_recording", video_id: video.public_id, sha1: file.sha1 }
    recording = mcp_tool(**attach, upload_id: stage_recording(source))
    source["videoTimeline"] = { "framesPerSecond" => 60, "segments" => [ [ 4, 300 ] ], "uploadId" => video.upload.public_id }
    upload_id = stage_recording(source)

    expect(mcp_tool(**attach, upload_id: upload_id)).to eq("code" => "upload_rejected")
    expect(mcp_tool(name: "confirm_upload", upload_id: upload_id)).to include("state" => "confirmed", "rejection_reason" => nil)
    expect(video.recordings.reload.pluck(:public_id)).to eq([ recording.fetch("id") ])
  end

  it "publishes the timeline only for its video upload and removes it when the video is replaced" do
    file = create(:catalog_file, release: create(:release, system: "n64"))
    video = published_video(file: file)
    source = recording_source(system: "n64", coreName: "Mupen64Plus-Next", chapters: [
      { "runs" => [ [ 0, 3, 0, 0, 0, 0 ] ], "pictureSha1" => "1" * 40 },
      { "runs" => [ [ 0, 180, 0, 0, 0, 0 ] ], "pictureSha1" => "2" * 40 }
    ])
    timeline = { "framesPerSecond" => 60, "segments" => [ [ 4, 70 ], [ 84, 95 ] ], "uploadId" => video.upload.public_id }
    source["videoTimeline"] = timeline
    attach = { name: "upload_recording", video_id: video.public_id, sha1: file.sha1 }
    invalid = stage_recording(source.merge("videoTimeline" => timeline.merge("uploadId" => SecureRandom.uuid)))
    expect(mcp_tool(**attach, upload_id: invalid)).to eq("code" => "target_mismatch")
    expect(mcp_tool(name: "confirm_upload", upload_id: invalid)).to include("state" => "confirmed")

    recording = mcp_tool(**attach, upload_id: stage_recording(source))
    route = "/v1/recordings/#{recording.fetch("id")}.json"
    get route
    expect(response.parsed_body.fetch("video_timeline")).to eq(
      "frames_per_second" => 60, "segments" => timeline.fetch("segments"))

    replacement = confirmed_upload(kind: "video", files: video_package_files)
    mcp_tool(name: "upload_video", sha1: file.sha1, kind: "playthrough",
      upload_id: replacement.public_id, video_id: video.public_id)
    get route
    expect(response).to have_http_status(:not_found)
    expect(video.recordings.reload).to be_empty
  end
end
