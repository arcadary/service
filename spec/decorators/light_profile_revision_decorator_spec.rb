require "rails_helper"

RSpec.describe LightProfileRevisionDecorator do
  let(:revision) { create(:light_profile_revision, created_at: Time.utc(2026, 11, 28, 18)) }

  it "shapes the public light as the document exactly as recorded" do
    expect(described_class.decorate(revision).as_json).to eq(revision.document)
  end

  it "shapes the internal history entry with what the reviewer saw and its withdrawal" do
    revision.update!(withdrawn_at: Time.utc(2026, 11, 29, 9), withdrawal_reason: "Wrong address.")
    expect(described_class.decorate(revision).history_json).to eq(
      "revision" => 1, "observed" => "The bar follows the hearts.", "reviewer" => "Synthetic Reviewer", "created_at" => "2026-11-28T18:00:00.000000Z",
      "withdrawal" => { "withdrawn_at" => "2026-11-29T09:00:00.000000Z", "reason" => "Wrong address." })
  end
end
