class LightProfileService
  def self.record(profile:, observed:, reviewer:)
    raise LightProfile::InvalidInput, "profile must be an object" unless profile.is_a?(Hash)

    document = LightProfileDocumentService.check!(document: profile.deep_stringify_keys)
    number = document.fetch("revision")
    LightProfileRevision.transaction do
      light_profile = LightProfile.find_or_initialize_by(public_id: document.fetch("id")) { |created| created.system = document.fetch("system") }
      raise LightProfile::TargetMismatch unless light_profile.system == document.fetch("system")

      existing = light_profile.revisions.find_by(number: number)
      next replay(revision: existing, document: document, observed: observed, reviewer: reviewer) if existing
      raise LightProfile::RevisionConflict unless number == light_profile.revisions.maximum(:number).to_i + 1

      media_files = bound_files(document: document)
      within_release_limit!(media_files: media_files, document: document)
      light_profile.save!
      light_profile.revisions.create!(number: number, document: document, media_files: media_files, observed: observed, reviewer: reviewer)
    end
  end

  def self.withdraw(profile_id:, revision:, reason:)
    LightProfileRevision.transaction do
      withdrawn = LightProfileRevision.joins(:light_profile).find_by(light_profiles: { public_id: profile_id }, number: revision)
      raise LightProfile::NotFound unless withdrawn

      withdrawn.update!(withdrawn_at: Time.current, withdrawal_reason: reason) unless withdrawn.withdrawn_at
      raise LightProfile::RevisionConflict unless withdrawn.withdrawal_reason == reason

      withdrawn
    end
  end

  def self.find(profile_id:)
    raise LightProfile::InvalidInput, "profile_id is not a profile id" unless profile_id.is_a?(String) && LightProfile::ID.match?(profile_id)

    light_profile = LightProfile.includes(:revisions).find_by(public_id: profile_id)
    raise LightProfile::NotFound unless light_profile

    light_profile
  end

  def self.revision(light_profile:, number:)
    revision = light_profile.revisions.find { |candidate| candidate.number == number }
    raise LightProfile::NotFound unless revision

    revision
  end

  def self.current(light_profile:)
    revisions = light_profile.revisions
    revisions.loaded? ? revisions.reject(&:withdrawn_at).max_by(&:number) : revisions.current.first
  end

  def self.current_for(release:)
    revisions = release.current_light_profile_revisions.uniq.select { |revision| revision.document.fetch("system") == release.system }
    revisions.sort_by { |revision| revision.document.fetch("id") }
  end

  def self.bound_files(document:)
    sha1s = document.fetch("files")
    media_files = MediaFile.where(sha1: sha1s).includes(:releases).to_a
    raise LightProfile::NotFound unless media_files.size == sha1s.size && media_files.all? { |media_file| media_file.releases.any? }
    raise LightProfile::TargetMismatch unless media_files.all? { |media_file| media_file.releases.any? { |release| release.system == document.fetch("system") } }

    media_files
  end
  private_class_method :bound_files

  def self.within_release_limit!(media_files:, document:)
    releases = media_files.flat_map(&:releases).uniq.select { |release| release.system == document.fetch("system") }
    full = releases.any? do |release|
      shown = current_for(release: release).map { |revision| revision.document.fetch("id") }
      shown.exclude?(document.fetch("id")) && shown.size >= LightProfile::RELEASE_LIMIT
    end
    raise LightProfile::LimitReached if full
  end
  private_class_method :within_release_limit!

  def self.replay(revision:, document:, observed:, reviewer:)
    raise LightProfile::RevisionConflict unless revision.document == document && revision.observed == observed && revision.reviewer == reviewer

    revision
  end
  private_class_method :replay
end
