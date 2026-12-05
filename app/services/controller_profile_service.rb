class ControllerProfileService
  def self.save(game:, system:, name:, bindings:, release_ids: nil)
    game.with_lock do
      profile = game.controller_profiles.find_or_initialize_by(system: system, name: name.strip)
      profile.update!(bindings: bindings.stringify_keys)
      unless release_ids.nil?
        ids = release_ids.map { |id| Integer(id.to_s, 10, exception: false) }.uniq
        selected = game.releases.where(system: system, id: ids).to_a
        raise Release::NotFound unless selected.size == ids.size

        profile.releases.where.not(id: ids).each { |release| release.update!(controller_profile: nil) }
        selected.each { |release| release.update!(controller_profile: profile) unless release.controller_profile_id == profile.id }
      end
      profile
    end
  end
end
