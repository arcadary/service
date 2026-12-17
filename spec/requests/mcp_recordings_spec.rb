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

  it "publishes the exact mounted Amiga disks and protects every disk in the recording" do
    release = create(:release, system: "amiga", kickstart: "a500-1.3", disk_count: 2, amiga_drive_count: 2)
    boot_disk = create(:catalog_file, release: release, disk_number: 1)
    second_disk = create(:catalog_file, release: release, disk_number: 2)
    video = published_video(file: boot_disk)
    source = recording_source(system: "amiga", coreName: "PUAE", coreVersion: "5.3.172eb664",
      gameSha1: boot_disk.sha1, disks: [ { "media" => "Private/Disk 2.adf", "sha1" => second_disk.sha1 } ],
      options: { "puae_model" => "A500", "puae_kickstart" => "kick34005.A500", "puae_floppy_multidrive" => "enabled" })
    attach = { name: "upload_recording", video_id: video.public_id, sha1: boot_disk.sha1 }
    published = mcp_tool(**attach, upload_id: stage_recording(source))
    setup = { "kickstart" => "a500-1.3", "disk_sha1s" => [ boot_disk.sha1, second_disk.sha1 ], "drive_count" => 2 }
    reference = { "id" => published.fetch("id"), "video_id" => video.public_id, "amiga_setup" => setup }

    get "/v1/recordings/#{published.fetch("id")}.json"
    expect(response.parsed_body).to eq(recording_document.merge(reference).merge("core" => { "name" => "PUAE", "version" => "5.3.172eb664" }))
    get "/v1/games/#{release.game.public_id}.json"
    expect(response.parsed_body.dig("releases", 0, "recordings")).to eq([ reference ])
    expect(mcp_tool(name: "remove_file", sha1: second_disk.sha1)).to eq("code" => "file_has_recordings")

    alternate_boot = create(:catalog_file, release: release, disk_number: 1)
    mismatched = source.merge("disks" => [ { "sha1" => alternate_boot.sha1 } ])
    expect(mcp_tool(**attach, upload_id: stage_recording(mismatched))).to eq("code" => "target_mismatch")
    expect(video.recordings.reload.pluck(:public_id)).to eq([ published.fetch("id") ])
  end

  it "accepts a shared secondary disk but protects its share while a recording uses it" do
    release = create(:release, system: "amiga", kickstart: "a500-1.3", disk_count: 2, amiga_drive_count: 2)
    owner = create(:release, game: release.game, system: "amiga", kickstart: "a500-1.3", disk_count: 2)
    boot_disk = create(:catalog_file, release: release, disk_number: 1)
    shared_disk = create(:catalog_file, release: owner, disk_number: 2)
    release.shared_disks.create!(file: shared_disk)
    video = published_video(file: boot_disk)
    source = recording_source(system: "amiga", coreName: "PUAE", gameSha1: boot_disk.sha1,
      disks: [ { "sha1" => shared_disk.sha1 } ], options: { "puae_floppy_multidrive" => "enabled" })
    published = mcp_tool(name: "upload_recording", video_id: video.public_id, sha1: boot_disk.sha1, upload_id: stage_recording(source))
    expect(published).to include("release_id" => release.id)
    edit = { name: "edit_release", id: release.id, shared_disks: [] }
    expect(mcp_tool(**edit)).to eq("code" => "file_has_recordings")

    mcp_tool(name: "remove_recording", recording_id: published.fetch("id"))
    expect(mcp_tool(**edit)).not_to have_key("code")
    expect(release.shared_disks.reload).to be_empty
  end

  it "publishes an Amiga recording made with the release's button actions and single drive, and keeps those settings while it exists" do
    release = create(:release, system: "amiga", kickstart: "a500plus-2.04", disk_count: 2,
      input_overrides: { "start_action" => "f1", "y_action" => "mouse_right" })
    boot_disk = create(:catalog_file, release: release, disk_number: 1)
    second_disk = create(:catalog_file, release: release, disk_number: 2)
    video = published_video(file: boot_disk)
    source = recording_source(system: "amiga", coreName: "PUAE", gameSha1: boot_disk.sha1, disks: [ { "sha1" => second_disk.sha1 } ],
      buttonActions: { "start" => "f1", "y" => "mouse_right" },
      options: { "puae_model" => "A500PLUS", "puae_kickstart" => "kick37175.A500", "puae_floppy_multidrive" => "disabled" })
    attach = { name: "upload_recording", video_id: video.public_id, sha1: boot_disk.sha1 }
    published = mcp_tool(**attach, upload_id: stage_recording(source))

    get "/v1/recordings/#{published.fetch("id")}.json"
    expect(response.parsed_body).to include(
      "input_overrides" => { "start_action" => "f1", "y_action" => "mouse_right" },
      "amiga_setup" => { "kickstart" => "a500plus-2.04", "disk_sha1s" => [ boot_disk.sha1, second_disk.sha1 ], "drive_count" => 1 })

    expect(mcp_tool(name: "edit_release", id: release.id, input_overrides: { "y_action" => "fire" })).to eq("code" => "release_has_recordings")
    expect(mcp_tool(name: "edit_release", id: release.id, amiga_drive_count: 2)).to eq("code" => "release_has_recordings")
    expect(mcp_tool(name: "edit_release", id: release.id, kickstart: "a500-1.3")).to eq("code" => "release_has_recordings")
    expect(mcp_tool(name: "edit_release", id: release.id, label: "Budget")).to include("label" => "Budget")

    options = source.fetch("options")
    [
      { "buttonActions" => { "start" => "f1" } },
      { "options" => options.merge("puae_floppy_multidrive" => "enabled") },
      { "options" => options.merge("puae_model" => "A500", "puae_kickstart" => "kick34005.A500") }
    ].each do |change|
      expect(mcp_tool(**attach, upload_id: stage_recording(source.merge(change)))).to eq("code" => "settings_mismatch")
    end
    expect(video.recordings.reload.pluck(:public_id)).to eq([ published.fetch("id") ])

    mcp_tool(name: "remove_recording", recording_id: published.fetch("id"))
    expect(mcp_tool(name: "edit_release", id: release.id, input_overrides: { "y_action" => "fire" })).not_to have_key("code")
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
        source.merge!("options" => { "vice_joyport" => "1", "vice_c64_model" => "C64 NTSC", "vice_drive_true_emulation" => "enabled" },
          "startKey" => "F1", "selectKey" => "Space", "buttonActions" => { "y" => "run_stop" })
        document["input_overrides"] = { "joystick_port" => "port_1", "video_standard" => "ntsc", "start_key" => "f1", "select_key" => "space",
          "y_action" => "run_stop", "true_drive_emulation" => "enabled" }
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
