require "rails_helper"

RSpec.describe Video, type: :model do
  subject { build(:video) }

  it { is_expected.to belong_to(:release).touch(true) }
  it { is_expected.to have_one(:encoding).class_name("VideoEncoding").dependent(:destroy) }
  it { is_expected.to have_many(:connections).class_name("VideoConnection").with_foreign_key(:source_video_id).dependent(:delete_all) }
  it { is_expected.to have_many(:incoming_connections).class_name("VideoConnection").with_foreign_key(:target_video_id).dependent(:delete_all) }
  it { is_expected.to have_and_belong_to_many(:compatibility_results) }
  it { is_expected.to validate_inclusion_of(:kind).in_array(Video::KINDS) }
  it { is_expected.to validate_uniqueness_of(:position).scoped_to(:release_id, :kind) }
  it { is_expected.to validate_presence_of(:title) }
  it { is_expected.to validate_length_of(:title).is_at_most(100) }
  it { is_expected.not_to allow_value("First\nclip").for(:title) }
  it { is_expected.to have_readonly_attribute(:public_id) }
end

RSpec.describe VideoEncoding, type: :model do
  subject { build(:video_encoding) }

  it { is_expected.to belong_to(:video).touch(true) }
  it { is_expected.to validate_uniqueness_of(:public_id) }
  it { is_expected.to have_readonly_attribute(:media) }
end

RSpec.describe VideoConnection, type: :model do
  subject { build(:video_connection, source_video: create(:video)) }

  it { is_expected.to belong_to(:source_video).class_name("Video").touch(true) }
  it { is_expected.to belong_to(:target_video).class_name("Video") }
  it { is_expected.to validate_uniqueness_of(:position).scoped_to(:source_video_id) }
  it { is_expected.to validate_uniqueness_of(:target_video_id).scoped_to(:source_video_id) }
  it { is_expected.to validate_length_of(:label).is_at_most(100) }
  it { is_expected.to allow_value(nil).for(:label) }
  it { is_expected.not_to allow_value("").for(:label) }

  it "connects only another video of the same release and kind" do
    source = create(:video)
    expect(build(:video_connection, source_video: source)).to be_valid
    expect(build(:video_connection, source_video: source, target_video: source)).not_to be_valid
    expect(build(:video_connection, source_video: source, target_video: create(:video))).not_to be_valid
  end
end
