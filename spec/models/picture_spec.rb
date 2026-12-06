require "rails_helper"
require_relative "../support/screenshot_helpers"

RSpec.describe Picture, type: :model do
  include ScreenshotHelpers

  it { is_expected.to validate_inclusion_of(:kind).in_array(%w[title gameplay poster landscape]) }

  it "accepts one poster taller than wide and one landscape wider than tall per game, without a release" do
    poster = upload_screenshot(release: create(:release), kind: "poster", bytes: png(width: 2, height: 3))
    kind_errors = ->(**attributes) { poster.dup.tap { |picture| picture.assign_attributes(sha256: "f" * 64, **attributes) }.tap(&:validate).errors.details[:kind] }

    expect(kind_errors.call(kind: "landscape", width: 16, height: 9)).to be_empty
    expect(kind_errors.call(kind: "landscape")).to eq([ { error: :invalid } ])
    expect(kind_errors.call(width: 3, height: 2)).to eq([ { error: :taken }, { error: :invalid } ])
    expect(kind_errors.call).to eq([ { error: :taken } ])
    expect(poster).to have_attributes(system: nil, release: nil)
    expect(poster.tap { |picture| picture.assign_attributes(system: "nes", release: create(:release, game: picture.game)) }).not_to be_valid
  end
end
