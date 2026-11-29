class ReleaseDecorator
  VERSION = 9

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
        .merge("compatibility" => @compatibility, "videos" => @release.videos.map { |video| VideoDecorator.decorate(video).as_json }, "lights" => @lights),
      game: GameDecorator.decorate(@release.game).as_json,
      media: @release.release_media.map { |medium| ReleaseMediumDecorator.decorate(medium).as_json },
      startup: @startup
    }
  end
end
