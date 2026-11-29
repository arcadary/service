class ReleaseService
  SHA1 = /\A[0-9a-fA-F]{40}\z/

  def self.find_by(sha1:)
    releases = containing(sha1: sha1)
    raise Release::AmbiguousRelease if releases.size > 1

    releases.first
  end

  def self.find(public_id:, includes: [])
    release = Release.includes(includes).find_by(public_id: public_id)
    raise Release::ReleaseNotFound unless release

    release
  end

  def self.containing(sha1:)
    checksum = normalize(sha1)
    ids = ReleaseMedium.joins(:media_file).where(media_files: { sha1: checksum }).distinct.pluck(:release_id)
    raise Release::ReleaseNotFound if ids.empty?

    releases = Release.where(id: ids).includes(:game, :screenshots, :compatibility_results, :current_light_profile_revisions,
      videos: VideoDecorator::PRELOAD, release_media: :media_file).order(:public_id).to_a
    releases.group_by(&:game_id).each do |game_id, siblings|
      screenshot = ScreenshotService.selected_for(game_id: game_id)
      siblings.each { |release| release.game.selected_screenshot = screenshot }
    end
    attach_playthrough_releases(releases: releases)
  end

  def self.validators(releases:)
    releases | releases.flat_map(&:playthrough_releases)
  end

  def self.attach_playthrough_releases(releases:)
    others = Release.where(game_id: releases.map(&:game_id), system: releases.map(&:system)).where.not(id: releases)
      .where(Video.where(Video.arel_table[:release_id].eq(Release.arel_table[:id])).arel.exists)
      .includes(videos: VideoDecorator::PRELOAD, release_media: :media_file).to_a
    groups = (releases.select { |release| release.videos.any? } + others).sort_by(&:public_id).group_by { |release| [ release.game_id, release.system ] }
    releases.each do |release|
      release.playthrough_releases = groups.fetch([ release.game_id, release.system ], []) - [ release ]
    end
  end
  private_class_method :attach_playthrough_releases

  def self.resource_for(sha1:)
    checksum = normalize(sha1)
    ids = ReleaseMedium.joins(:media_file).where(media_files: { sha1: checksum }).distinct.limit(2).pluck(:release_id)
    raise Release::ReleaseNotFound if ids.empty?

    { sha1: checksum, resource: ids.size == 1 ? :release : :media }
  end

  def self.synchronize_checksum(release_id:)
    release = Release.includes(release_media: :media_file).find(release_id)
    checksum = release.release_media.first&.media_file&.sha1
    release.update!(sha1: checksum) if checksum && checksum != release.sha1
  end

  def self.normalize(sha1)
    sha1 = sha1.to_s
    raise Release::InvalidSha1 unless SHA1.match?(sha1)

    sha1.downcase
  end
  private_class_method :normalize
end
