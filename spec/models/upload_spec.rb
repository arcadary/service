require "rails_helper"

RSpec.describe Upload, type: :model do
  it { is_expected.to have_many(:files).class_name("UploadFile").dependent(:delete_all) }
  it { is_expected.to validate_inclusion_of(:kind).in_array(%w[screenshot video recording]) }
  it { is_expected.to validate_inclusion_of(:state).in_array(Upload::STATES) }
end

RSpec.describe UploadFile, type: :model do
  it { is_expected.to belong_to(:upload) }

  it "accepts package-relative names and refuses anything that could leave the upload's folder" do
    expect(%w[chapter-001.webm folder/chapter-001.webm chapters.vtt].all? { |name| described_class.valid_name?(name) }).to be(true)
    expect([ "../chapter-001.webm", "/chapter-001.webm", "folder//a.webm", "a b.webm", "a\\b.webm" ].none? { |name| described_class.valid_name?(name) }).to be(true)
  end
end
