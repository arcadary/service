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
    [ { "expansion_port" => "family_basic_keyboard" }, { "controller_port" => "none" }, [ "expansion_port" ], "none" ].each do |overrides|
      expect(build(:release, input_overrides: overrides)).not_to be_valid
    end
    expect(build(:release, system: "c64", input_overrides: { "expansion_port" => "none" })).not_to be_valid
  end

  it "accepts button actions beyond the original controller alongside hardware settings" do
    expect(build(:release, system: "nes", input_overrides: { "y_action" => "a", "expansion_port" => "none" })).to be_valid
    expect(build(:release, system: "snes", input_overrides: { "l2_action" => "select" })).to be_valid
    expect(build(:release, system: "n64", input_overrides: { "y_action" => "c_up" })).to be_valid
    expect(build(:release, system: "arcade", mame_shortname: "pacman", input_overrides: { "y_action" => "select", "two_player_start" => "select_start" })).to be_valid
    expect(build(:release, system: "snes", input_overrides: { "two_player_start" => "select_start" })).not_to be_valid
    expect(build(:release, system: "nes", input_overrides: { "y_action" => "z" })).not_to be_valid
  end

  it "stores guidance for triggers and stick clicks" do
    expect(build(:release, controls: %w[l2 r2 l3 r3].map { |button| { "button" => button, "action" => "Use item" } })).to be_valid
  end
end
