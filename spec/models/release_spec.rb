require "rails_helper"

RSpec.describe Release, type: :model do
  it { is_expected.to belong_to(:game).touch(true) }

  it "accepts only the input overrides registered for its own system" do
    expect(build(:release, input_overrides: {})).to be_valid
    expect(build(:release, input_overrides: { "expansion_port" => "none" })).to be_valid
    [ { "expansion_port" => "family_basic_keyboard" }, { "controller_port" => "none" }, [ "expansion_port" ], "none" ].each do |overrides|
      expect(build(:release, input_overrides: overrides)).not_to be_valid
    end
    expect(build(:release, system: "c64", input_overrides: { "expansion_port" => "none" })).not_to be_valid
  end
end
