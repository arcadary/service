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

  it "names the rule that refused a recording" do
    chapter = recording_source.fetch("chapters").first
    {
      { "system" => "unknown" } => "unsupported_system",
      { "system" => "snes" } => "unsupported_core",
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
end
