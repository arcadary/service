require "rails_helper"
require_relative "../support/recording_helpers"

RSpec.describe RecordingService do
  include RecordingHelpers

  def parse(source)
    described_class.parse(bytes: JSON.generate(source))
  end

  it "joins the chapters into one run list from power-on with a cumulative checkpoint per chapter" do
    expect(parse(recording_source).deep_stringify_keys).to eq(
      recording_document.except("core").merge("core_name" => "Mesen", "core_version" => "0.9.9"))
  end

  it "accepts the recorder's Game Boy system name and the launcher's fixed model" do
    source = recording_source(system: "gameboy", coreName: "SameBoy", coreVersion: "1.0.5+ea667ad",
      options: { "sameboy_model" => "Game Boy" })
    expect(described_class.parse(bytes: JSON.generate(source), target_system: "gb").deep_stringify_keys).to eq(
      recording_document.except("core").merge("core_name" => "SameBoy", "core_version" => "1.0.5+ea667ad"))
  end

  it "uses launcher defaults for C64 options that match the replay configuration" do
    source = recording_source(system: "c64", coreName: "VICE x64sc", options: { "vice_drive_true_emulation" => "disabled" })

    expect(parse(source)).not_to have_key(:input_overrides)
  end

  it "keeps the C64 Select key and button actions a replay needs" do
    source = recording_source(system: "c64", coreName: "VICE x64sc", startKey: "F7", selectKey: "Return",
      buttonActions: { "y" => "run_stop", "l2" => "fire" })

    expect(parse(source).fetch(:input_overrides))
      .to eq("start_key" => "f7", "select_key" => "return", "y_action" => "run_stop", "l2_action" => "fire")
  end

  it "rejects C64 settings and input formats the launcher cannot replay" do
    chapter = recording_source.fetch("chapters").first
    {
      { "options" => { "vice_joyport" => "3" } } => "unsupported_options",
      { "options" => { "vice_drive_true_emulation" => "enabled" } } => "unsupported_options",
      { "options" => { "vice_unknown" => nil } } => "unsupported_options",
      { "startKey" => "ESCAPE" } => "unsupported_options",
      { "buttonActions" => { "guide" => "space" } } => "unsupported_options",
      { "buttonActions" => { "a" => "mouse_left" } } => "unsupported_options",
      { "startKey" => "F1", "buttonActions" => { "start" => "space" } } => "unsupported_options",
      { "chapters" => [ chapter.merge("runs" => [ [ 0, 3, [ 282 ] ] ]) ] } => "invalid_recording_chapters"
    }.each do |change, reason|
      source = recording_source(system: "c64", coreName: "VICE x64sc", **change)
      expect { parse(source) }.to raise_error(Upload::Rejected, reason)
    end
  end

  it "names the rule that refused a recording" do
    chapter = recording_source.fetch("chapters").first
    {
      { "system" => "unknown" } => "unsupported_system",
      { "system" => "snes" } => "unsupported_core",
      { "system" => "gb", "coreName" => "SameBoy", "options" => { "sameboy_model" => "Game Boy Color" } } => "unsupported_options",
      { "system" => "gbc", "coreName" => "SameBoy", "options" => { "sameboy_model" => "Game Boy" } } => "unsupported_options",
      { "coreName" => "FCEUmm" } => "unsupported_core",
      { "system" => "atari2600" } => "unsupported_core",
      { "coreVersion" => " " } => "unsupported_core",
      { "coreVersion" => "1.3e " } => "unsupported_core",
      { "coreVersion" => "1.3e  8a88014" } => "unsupported_core",
      { "options" => { "mesen_overclock" => "enabled" } } => "unsupported_options",
      { "chapters" => [] } => "invalid_recording_chapters",
      { "chapters" => [ chapter.merge("runs" => [ [ 65_536, 3 ] ]) ] } => "invalid_recording_chapters",
      { "chapters" => [ chapter.merge("pictureSha1" => "A" * 40) ] } => "invalid_recording_chapters",
      { "chapters" => [ chapter.merge("runs" => [ [ 0, Recording::MAX_FRAMES + 1 ] ]) ] } => "invalid_recording_chapters",
      { "videoStart" => 4 } => "invalid_video_start"
    }.each do |change, reason|
      expect { parse(recording_source(**change)) }.to raise_error(Upload::Rejected, reason)
    end
    expect { described_class.parse(bytes: "[]") }.to raise_error(Upload::Rejected, "invalid_recording_file")
    expect { described_class.parse(bytes: "{\"system\":\"\xff\"}".b) }.to raise_error(Upload::Rejected, "invalid_recording_file")
  end
  it "preserves edited video spans in the order they appear" do
    source = recording_source(system: "n64", coreName: "Mupen64Plus-Next")
    source["chapters"].each { |chapter| chapter["runs"].each { |run| run.concat([ 0, 0, 0, 0 ]) } }
    timeline = { "framesPerSecond" => 60, "segments" => [ [ 4, 2 ], [ 8, 5 ] ], "uploadId" => SecureRandom.uuid }
    expect(parse(source.merge("videoTimeline" => timeline)).fetch(:video_timeline)).to eq(
      "frames_per_second" => 60, "segments" => [ [ 4, 2 ], [ 8, 5 ] ], "upload_id" => timeline.fetch("uploadId"))

    [ [], [ [ 0, 2 ] ], [ [ 4, 0 ] ], [ [ 4, 4 ], [ 7, 2 ] ], [ [ 8, 6 ] ] ].each do |segments|
      expect { parse(source.merge("videoTimeline" => timeline.merge("segments" => segments))) }
        .to raise_error(Upload::Rejected, "invalid_video_timeline")
    end
    expect { parse(recording_source(videoTimeline: timeline)) }
      .to raise_error(Upload::Rejected, "invalid_video_timeline")
  end
  it "merges only adjacent Nintendo 64 runs with the same buttons and axes" do
    source = recording_source(system: "n64", coreName: "Mupen64Plus-Next", chapters: [
      { "runs" => [ [ 0, 3, 0, 0, 0, 0 ] ], "pictureSha1" => "1" * 40 },
      { "runs" => [ [ 0, 2, 0, 0, 0, 0 ], [ 0, 1, 123, -32767, 456, 0 ] ], "pictureSha1" => "2" * 40 }
    ])
    expect(parse(source).fetch(:inputs)).to eq([ [ 0, 5, 0, 0, 0, 0 ], [ 0, 1, 123, -32767, 456, 0 ] ])
    source.fetch("chapters").last.fetch("runs").last[3] = -32768
    expect { parse(source) }.to raise_error(Upload::Rejected, "invalid_recording_chapters")
  end
end
