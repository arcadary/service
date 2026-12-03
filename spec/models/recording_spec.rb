require "rails_helper"
require_relative "../support/recording_helpers"

RSpec.describe Recording, type: :model do
  include RecordingHelpers

  it { is_expected.to belong_to(:video) }
  it { is_expected.to belong_to(:release).touch(true) }
  it { is_expected.to belong_to(:file).class_name("CatalogFile") }
  it { is_expected.to validate_inclusion_of(:core_name).in_array(%w[Mesen]) }

  it "belongs to a release of the video's game and system and to a file of that release" do
    file = create(:catalog_file)
    recording = published_recording(file: file)
    expect(recording).to be_valid

    recording.file = create(:catalog_file)
    expect(recording).not_to be_valid
    recording.file = file
    recording.release = create(:release)
    expect(recording).not_to be_valid
  end
end
