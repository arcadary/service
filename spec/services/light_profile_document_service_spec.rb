require "rails_helper"

RSpec.describe LightProfileDocumentService do
  let(:zelda) { JSON.parse(file_fixture("light_profiles/alttp-usa.json").read) }

  def refuses(document, because:)
    expect { described_class.check!(document: document) }.to raise_error(LightProfile::InvalidInput, because)
  end

  it "accepts the Zelda trial profile and the launcher spike's other file-bound profiles" do
    %w[alttp-usa bruce-lee-c64 smb-europe smb3-usa].each do |name|
      document = JSON.parse(file_fixture("light_profiles/#{name}.json").read)
      expect(described_class.check!(document: document)).to eq(document)
    end
  end

  it "refuses what the schema does not allow, and each rule it cannot express" do
    refuses(JSON.parse(file_fixture("light_profiles/c64-media.json").read), because: "must follow light profile schema 1")
    refuses(zelda.deep_merge("values" => { "health" => { "settle" => 3.0 } }), because: "must use integers for whole numbers")
    refuses(zelda.merge("title" => "Zelda\u0007"), because: "must not contain control characters")
    refuses(zelda.merge("active_when" => [ { "value" => "magic", "above" => 0 } ]), because: "conditions and layers must name defined values")
    refuses(zelda.deep_merge("layers" => [ zelda.dig("layers", 0).merge("colours" => zelda.dig("layers", 0, "colours").reverse) ]), because: "colour stops must ascend")
    numbers = (1..32).map { |number| number + 0.123456789 }
    refuses(zelda.merge("layers" => Array.new(8) { { "show" => "flash", "when" => Array.new(8) { { "value" => "health", "in" => numbers } } } }), because: "must be at most 8192 bytes as JSON")
  end
end
