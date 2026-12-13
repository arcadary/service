require "rails_helper"

RSpec.describe C64ReferenceImportService do
  it "keeps curated entries and reports a checksum already assigned to another system" do
    c64 = create(:release, system: "c64", dat_name: "Reviewed title", year: 1985)
    curated = create(:catalog_file, release: c64, sha1: "1" * 40, status: "unverified")
    other_system = create(:catalog_file, sha1: "2" * 40)
    entries = [ curated.sha1, other_system.sha1, "3" * 40 ].map.with_index do |sha1, i|
      described_class::Entry.new(name: "Title #{i} (Europe)", file_name: "Title #{i} (Europe).tap",
        region: "Europe", size: 48, sha1: sha1)
    end
    importer = described_class.new(entries: entries, mapping: [])

    expect { expect(importer.run(apply: false)).to include(existing: 1, missing: 1) }.not_to change(CatalogFile, :count)
    result = importer.run(apply: true)
    expect(result).to include(existing: 1, created: 1)
    expect(result.fetch(:conflicts)).to contain_exactly(include(sha1: other_system.sha1, reason: "different_system"))
    expect(importer.run(apply: true)).to include(existing: 2, created: 0)
    expect(curated.reload).to have_attributes(release_id: c64.id, status: "unverified")
    expect(c64.reload).to have_attributes(dat_name: "Reviewed title", year: 1985)
    expect(CatalogService.file(sha1: "3" * 40)).to have_attributes(status: "verified", source: "dat", size: 48)
  end
end
