require "rails_helper"

RSpec.describe CatalogFile, type: :model do
  it "enforces lowercase SHA-1 and an admin note even on bulk writes" do
    file = build(:catalog_file, release: create(:release))
    attributes = file.attributes.except("id", "created_at", "updated_at")
    expect { described_class.insert_all!([ attributes.merge("sha1" => "Z" * 40) ]) }.to raise_error(ActiveRecord::StatementInvalid)
    expect { described_class.insert_all!([ attributes.merge("source" => "admin") ]) }.to raise_error(ActiveRecord::StatementInvalid)
  end

  it "purges both cached documents after adding a checksum and purges lookups when the release changes" do
    allow(CdnService).to receive(:purge_later)
    release = create(:release)
    file = create(:catalog_file, release: release)
    game_url = CatalogService.game_url(public_id: release.game.public_id)
    file_url = CatalogService.file_url(sha1: file.sha1)
    expect(CdnService).to have_received(:purge_later).with(files: [ game_url ]).at_least(:twice)
    expect(CdnService).to have_received(:purge_later).with(files: [ file_url ])
    release.update!(region: "Europe")
    expect(CdnService).to have_received(:purge_later).with(files: [ file_url ]).twice
  end
end
