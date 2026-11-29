class ReleaseDecorator
  VERSION = 10

  def self.decorate(release, sha1: release.sha1)
    new(release, sha1: sha1)
  end

  def self.version
    [ VERSION, *GameDecorator.version, *ReleaseMediumDecorator.version, *ScreenshotDecorator.version, *ReleaseControllerProfileDecorator.version, *CompatibilityResultDecorator.version, *VideoDecorator.version, *LightProfileRevisionDecorator.version ]
  end

  def initialize(release, sha1:)
    @release, @sha1 = release, sha1
    @startup = ReleaseStartupService.for_release(release: release)
    @compatibility = CompatibilityResultDecorator.current(CompatibilityService.current(release: release, startup_revision: @startup.fetch("revision")))
    @lights = LightProfileService.current_for(release: release).map { |revision| LightProfileRevisionDecorator.decorate(revision).as_json }
  end

  def as_json(*)
    {
      release: @release.slice(:system, :region, :revision).merge("id" => @release.public_id, "sha1" => @sha1,
        "screenshots" => @release.screenshots.map { |screenshot| ScreenshotDecorator.decorate(screenshot).as_json })
        .merge(@release.controller_profile ? { "controller_profile" => ReleaseControllerProfileDecorator.decorate(@release.controller_profile).as_json } : {})
        .merge("compatibility" => @compatibility, "videos" => videos(release: @release), "lights" => @lights),
      game: GameDecorator.decorate(@release.game).as_json.merge(playthroughs: @release.playthrough_releases.map { |source| playthrough(release: source) }),
      media: media(release: @release),
      startup: @startup
    }
  end

  private
    def playthrough(release:)
      { "release_id" => release.public_id }.merge(release.slice(:region, :revision), "media" => media(release: release), "videos" => videos(release: release))
    end

    def videos(release:)
      release.videos.map { |video| VideoDecorator.decorate(video).as_json }
    end

    def media(release:)
      release.release_media.map { |medium| ReleaseMediumDecorator.decorate(medium).as_json }
    end
end
