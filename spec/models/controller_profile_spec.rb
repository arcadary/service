require "rails_helper"

RSpec.describe ControllerProfile do
  it "accepts bounded N64 stick routing rules and rejects them on SNES" do
    profile = described_class.new(game: create(:game), system: "n64", name: "Gamepad", bindings: {
      "pad_swap_x" => "always", "pad_swap_y" => "000104&01=01", "pad_sticks_when" => "000101&ff=04,000104&fc=00",
      "pad_reverse_right_y" => "000105&01=00", "pad_left_stick_action" => "Move", "pad_right_stick_action" => "Look"
    })
    expect(profile).to be_valid
    profile.system = "snes"
    expect(profile).not_to be_valid
    profile.system = "n64"
    profile.bindings["pad_swap_y"] = "800000&01=01"
    expect(profile).not_to be_valid
  end

  it "rejects multiline stick rules and action labels" do
    profile = described_class.new(game: create(:game), system: "n64", name: "Gamepad")
    profile.bindings = { "pad_swap_x" => "always\nxx" }
    expect(profile).not_to be_valid
    profile.bindings = { "pad_left_stick_action" => "Move\nLook" }
    expect(profile).not_to be_valid
  end
end
