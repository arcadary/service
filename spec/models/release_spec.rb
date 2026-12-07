require "rails_helper"

RSpec.describe Release, type: :model do
  it { is_expected.to belong_to(:game).touch(true) }

  it "enforces one preferred release per game and system in the database" do
    preferred = create(:release, preferred: true)
    other = create(:release, game: preferred.game)
    expect { other.update_column(:preferred, true) }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "accepts only the input overrides registered for its own system" do
    expect(build(:release, input_overrides: {})).to be_valid
    expect(build(:release, input_overrides: { "expansion_port" => "none" })).to be_valid
    sticks = { "stick_layouts" => "1.1_walk_turn_1.2_look_turn" }
    expect(build(:release, system: "n64", input_overrides: sticks)).to be_valid
    expect(build(:release, system: "nes", input_overrides: sticks)).not_to be_valid
    [ { "expansion_port" => "family_basic_keyboard" }, { "controller_port" => "none" }, [ "expansion_port" ], "none" ].each do |overrides|
      expect(build(:release, input_overrides: overrides)).not_to be_valid
    end
    expect(build(:release, system: "c64", input_overrides: { "expansion_port" => "none" })).not_to be_valid
  end
end
