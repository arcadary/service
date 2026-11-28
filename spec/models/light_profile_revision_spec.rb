require "rails_helper"

RSpec.describe LightProfileRevision, type: :model do
  subject { build(:light_profile_revision) }

  it { is_expected.to belong_to(:light_profile) }
  it { is_expected.to have_and_belong_to_many(:media_files) }
  it { is_expected.to validate_length_of(:observed).is_at_most(LightProfileRevision::TEXT_LENGTH) }
  it { is_expected.to validate_length_of(:reviewer).is_at_most(LightProfileRevision::SHORT_LENGTH) }
  it { is_expected.not_to allow_value("Line one\nLine two").for(:observed) }

  it "keeps a recorded revision unchanged except for one final withdrawal" do
    revision = create(:light_profile_revision)
    expect { revision.update!(observed: "Changed.") }.to raise_error(ActiveRecord::ReadonlyAttributeError)
    expect(revision.update(withdrawn_at: Time.current)).to be(false)
    revision.update!(withdrawn_at: Time.current, withdrawal_reason: "Wrong address.")
    expect(revision.update(withdrawn_at: nil, withdrawal_reason: nil)).to be(false)
  end
end
