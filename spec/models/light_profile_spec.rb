require "rails_helper"

RSpec.describe LightProfile, type: :model do
  subject { build(:light_profile) }

  it { is_expected.to have_many(:revisions).class_name("LightProfileRevision").dependent(:restrict_with_exception) }
  it { is_expected.to validate_uniqueness_of(:public_id) }
  it { is_expected.to validate_inclusion_of(:system).in_array(Release::SYSTEMS) }
  it { is_expected.not_to allow_value("Alttp").for(:public_id) }
  it { is_expected.to have_readonly_attribute(:public_id) }
  it { is_expected.to have_readonly_attribute(:system) }
end
