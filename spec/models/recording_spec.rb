require "rails_helper"
require_relative "../support/recording_helpers"

RSpec.describe Recording, type: :model do
  include RecordingHelpers

  it { is_expected.to belong_to(:video) }
  it { is_expected.to belong_to(:release).touch(true) }
  it { is_expected.to belong_to(:file).class_name("CatalogFile") }

  it "binds the emulator core, video and file to the recording's release" do
    file = create(:catalog_file)
    recording = published_recording(file: file)
    expect(recording).to be_valid

    recording.core_name = "tia"
    expect(recording).not_to be_valid
    expect(recording.errors.of_kind?(:core_name, :inclusion)).to be(true)
    recording.core_name = "Mesen"

    recording.file = create(:catalog_file)
    expect(recording).not_to be_valid
    recording.file = file
    recording.release = create(:release)
    expect(recording).not_to be_valid
  end
end
