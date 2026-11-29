require "rails_helper"

RSpec.describe MediaFileAlternate, type: :model do
  subject { build(:media_file_alternate) }

  it { is_expected.to belong_to(:media_file) }
  it { is_expected.to validate_uniqueness_of(:sha1) }
  it { is_expected.not_to allow_value("A" * 40).for(:sha1) }
  it { is_expected.to validate_presence_of(:reason) }
  it { is_expected.to validate_presence_of(:added_by) }
  it { is_expected.to validate_numericality_of(:size).only_integer.is_greater_than_or_equal_to(0).allow_nil }

  it "is not valid with the SHA-1 of a media file, and a media file is not valid with an alternate's" do
    file = create(:media_file)
    expect(build(:media_file_alternate, sha1: file.sha1)).not_to be_valid
    alternate = create(:media_file_alternate)
    expect(build(:media_file, sha1: alternate.sha1)).not_to be_valid
  end

  it "touches the releases of its media file when added and removed" do
    release = create(:release)
    release.update_columns(updated_at: 1.day.ago)
    alternate = create(:media_file_alternate, media_file: release.media_files.sole)
    expect(release.reload.updated_at).to be > 1.minute.ago
    release.update_columns(updated_at: 1.day.ago)
    alternate.destroy!
    expect(release.reload.updated_at).to be > 1.minute.ago
  end
end
