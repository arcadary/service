class GameMergeService
  FACTS = %i[titles preferred_system developer genre players about impact significance controls].freeze

  def self.conflicts(source:, target:)
    return [ "same_game" ] if source.id == target.id

    artwork = Picture::ARTWORK_KINDS.select { |kind| [ source, target ].all? { |game| game.pictures.where(kind: kind).exists? } }
    shared = {
      "picture" => source.pictures.where(sha256: target.pictures.select(:sha256)).exists?,
      "video" => source.videos.where(system: target.videos.select(:system)).exists?,
      "preferred_release" => source.releases.where(preferred: true, system: target.releases.where(preferred: true).select(:system)).exists?,
      "controller_profile" => source.controller_profiles.pluck(:system, :name).intersect?(target.controller_profiles.pluck(:system, :name)),
      "controls" => source.controls.present? && target.controls.present? && source.controls != target.controls
    }
    artwork + shared.select { |_, found| found }.keys
  end

  def self.merge(source_id:, target_id:)
    Game.transaction do
      source = find(public_id: source_id)
      target = find(public_id: target_id)
      conflict = conflicts(source: source, target: target).first
      raise Game::MergeConflict, conflict if conflict

      source.controller_profiles.each { |profile| profile.update!(game: target) }
      source.releases.each do |release|
        release.game = target
        release.save!(context: :merge_game)
      end
      target.update!(FACTS.select { |fact| target[fact].blank? && source[fact].present? }.index_with { |fact| source[fact] })
      append(records: source.pictures, group: target.pictures)
      append(records: source.videos, group: target.videos)
      source.reload.destroy!
    end
    CatalogService.game(public_id: target_id)
  end

  def self.find(public_id:)
    Game.find_by(public_id: public_id) || raise(Game::NotFound)
  end
  private_class_method :find

  def self.append(records:, group:)
    game = group.proxy_association.owner
    records.each do |record|
      last = group.where(system: record.system, kind: record.kind).maximum(:position)
      record.update!(game: game, position: last ? last + 1 : 0)
    end
  end
  private_class_method :append
end
