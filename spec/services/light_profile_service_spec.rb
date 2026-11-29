require "rails_helper"

RSpec.describe LightProfileService do
  include ActiveSupport::Testing::TimeHelpers

  let(:zelda) { JSON.parse(file_fixture("light_profiles/alttp-usa.json").read) }
  let!(:release) { create(:release, system: "snes", sha1: zelda.dig("files", 0)) }

  def record(profile: zelda, **overrides)
    described_class.record(profile: profile, observed: "The strip shows Link's hearts and flashes on each hit.", reviewer: "Synthetic Reviewer", **overrides)
  end

  def withdraw(**overrides)
    described_class.withdraw(profile_id: "alttp", revision: 1, reason: "The hearts read the wrong address after a save.", **overrides)
  end

  describe ".record" do
    it "creates the profile with its first revision, binds the files and moves every release holding them" do
      shared = create(:release_medium, media_file: release.media_files.sole)
      travel_to(Time.utc(2026, 11, 20, 12)) { [ release, shared.release ].each(&:touch) }
      travel_to(Time.utc(2026, 11, 21, 12)) do
        revision = record
        expect(revision).to have_attributes(number: 1, document: zelda, reviewer: "Synthetic Reviewer", media_files: release.media_files.to_a)
        expect(revision.light_profile).to have_attributes(public_id: "alttp", system: "snes")
        expect([ release.reload.updated_at, shared.release.reload.updated_at ]).to all(eq(Time.current))
      end
    end

    it "returns an existing revision recorded again with equal arguments and refuses any other number or change" do
      first = record
      expect(record).to eq(first)
      expect(record(profile: zelda.deep_symbolize_keys)).to eq(first)
      expect { record(observed: "Only the hearts were checked.") }.to raise_error(LightProfile::RevisionConflict)
      expect { record(profile: zelda.merge("title" => "Zelda")) }.to raise_error(LightProfile::RevisionConflict)
      expect { record(profile: zelda.merge("revision" => 3)) }.to raise_error(LightProfile::RevisionConflict)
      expect { record(profile: zelda.merge("id" => "alttp-jp", "revision" => 2)) }.to raise_error(LightProfile::RevisionConflict)
      expect(record(profile: zelda.merge("revision" => 2))).to have_attributes(number: 2)
      expect(LightProfileRevision.count).to eq(2)
    end

    it "binds only files of catalog releases of the profile's system and keeps the profile's system" do
      expect { record(profile: zelda.merge("files" => [ "0" * 40 ])) }.to raise_error(LightProfile::NotFound)
      expect { record(profile: zelda.merge("files" => [ create(:release, system: "nes").sha1 ])) }.to raise_error(LightProfile::TargetMismatch)
      record
      nes = create(:release, system: "nes")
      expect { record(profile: zelda.merge("revision" => 2, "system" => "nes", "files" => [ nes.sha1 ])) }.to raise_error(LightProfile::TargetMismatch)
    end

    it "shows at most four current profiles on a release, counting a new revision of one already shown as the same profile" do
      %w[alttp-hearts alttp-magic alttp-rupees alttp-keys].each { |id| record(profile: zelda.merge("id" => id)) }
      other = create(:release, system: "snes")

      expect { record(profile: zelda.merge("id" => "alttp-bombs")) }.to raise_error(LightProfile::LimitReached)
      expect { record(profile: zelda.merge("id" => "alttp-bombs", "files" => [ other.sha1, release.sha1 ])) }.to raise_error(LightProfile::LimitReached)
      expect(record(profile: zelda.merge("id" => "alttp-keys", "revision" => 2))).to have_attributes(number: 2)
      expect(record(profile: zelda.merge("id" => "alttp-bombs", "files" => [ other.sha1 ]))).to have_attributes(number: 1)
      expect(described_class.current_for(release: release.reload).size).to eq(LightProfile::RELEASE_LIMIT)
    end

    it "refuses an invalid document or text and writes nothing" do
      expect { record(profile: zelda.merge("script" => "flash()")) }.to raise_error(LightProfile::InvalidInput)
      expect { record(profile: zelda.merge("layers" => [ { "show" => "bar", "value" => "health", "max" => 160, "map" => { "7" => "#ff0000" } } ])) }
        .to raise_error(LightProfile::InvalidInput)
      expect { record(profile: "alttp") }.to raise_error(LightProfile::InvalidInput)
      expect { record(observed: "Line one\nLine two") }.to raise_error(ActiveRecord::RecordInvalid)
      expect { record(reviewer: "x" * 101) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(LightProfile.count).to eq(0)
    end
  end

  describe ".withdraw" do
    it "withdraws a revision so the newest one left is current again, and moves the releases" do
      first = record
      second = record(profile: zelda.merge("revision" => 2))
      expect(described_class.current_for(release: release.reload)).to eq([ second ])

      travel_to(1.day.from_now) do
        expect(withdraw(revision: 2)).to have_attributes(number: 2, withdrawn_at: Time.current, withdrawal_reason: "The hearts read the wrong address after a save.")
        expect(release.reload.updated_at).to eq(Time.current)
      end
      expect(described_class.current_for(release: release.reload)).to eq([ first ])
      withdraw
      expect(described_class.current_for(release: release.reload)).to eq([])
      expect(described_class.current(light_profile: first.light_profile.reload)).to be_nil
    end

    it "returns a revision withdrawn again with the same reason and refuses another reason or an unknown target" do
      record
      first = withdraw
      expect(withdraw).to eq(first)
      expect { withdraw(reason: "Another reason.") }.to raise_error(LightProfile::RevisionConflict)
      expect { withdraw(revision: 2) }.to raise_error(LightProfile::NotFound)
      expect { withdraw(profile_id: "smb") }.to raise_error(LightProfile::NotFound)
      record(profile: zelda.merge("revision" => 2))
      expect { withdraw(revision: 2, reason: " ") }.to raise_error(ActiveRecord::RecordInvalid)
    end
  end

  describe ".current" do
    it "picks the newest revision not withdrawn, from loaded revisions or the database" do
      first = record
      record(profile: zelda.merge("revision" => 2))
      withdraw(revision: 2)
      expect(described_class.current(light_profile: described_class.find(profile_id: "alttp"))).to eq(first)
      expect(described_class.current(light_profile: LightProfile.find_by!(public_id: "alttp"))).to eq(first)
    end
  end

  describe ".current_for" do
    it "lists the current revision of every profile of the release's system binding one of its files, by profile id" do
      second_disk = create(:release_medium, release: release)
      bruce = create(:light_profile_revision, light_profile: create(:light_profile, public_id: "bruce-lee"), media_files: [ second_disk.media_file ])
      zelda_revision = record
      create(:light_profile_revision, light_profile: create(:light_profile, public_id: "unrelated"))
      create(:light_profile_revision, light_profile: create(:light_profile, public_id: "another-system", system: "nes"), media_files: [ second_disk.media_file ])

      expect(described_class.current_for(release: Release.includes(:current_light_profile_revisions).find(release.id))).to eq([ zelda_revision, bruce ])
    end
  end
end
