class CatalogEditService
  class InvalidInput < StandardError; end

  def self.create_game(attributes:)
    Game.create!(attributes)
  end

  def self.create_release(game_id:, attributes:)
    CatalogService.game(public_id: game_id).releases.create!(attributes)
  end

  def self.move_file(sha1:, release_id:)
    file = CatalogService.file(sha1: sha1)
    target = CatalogService.release(id: release_id)
    if file.videos.exists? && (file.release.game_id != target.game_id || file.release.system != target.system)
      raise Video::TargetMismatch
    end

    file.update!(release: target)
    file
  end

  def self.game(id:, attributes:)
    raise InvalidInput if attributes.empty?

    game = CatalogService.game(public_id: id)
    if attributes.key?(:cover_picture_id) && attributes[:cover_picture_id] && !game.pictures.exists?(id: attributes[:cover_picture_id])
      raise Picture::NotFound
    end
    game.update!(attributes)
    CatalogService.game(public_id: id)
  end

  def self.release(id:, attributes:)
    raise InvalidInput if attributes.empty?

    CatalogService.release(id: id).tap { |release| release.update!(attributes) }
  end

  def self.add_file(release_id:, sha1:, status:, note:, size: nil)
    release = CatalogService.release(id: release_id)
    release.files.create!(sha1: sha1, status: status, note: note, size: size, source: "admin")
  end

  def self.verify(release_id:, sha1:, layer:, status:, core_version: nil, tested_at: nil, reason: nil)
    begin
      timestamp = Time.iso8601(tested_at) if tested_at
    rescue ArgumentError
      raise InvalidInput
    end
    raise InvalidInput if status != "unknown" && (core_version.blank? || timestamp.nil?)

    release = if status == "unknown" && sha1.blank?
      CatalogService.release(id: release_id)
    else
      file = CatalogService.file(sha1: sha1)
      raise InvalidInput unless file.release_id == release_id

      file.release
    end

    prefix = Release::VERIFICATION_LAYERS.fetch(layer.to_sym) { raise InvalidInput }
    attributes = { status: status, reason: reason, core_version: core_version, tested_at: timestamp }
    if status == "unknown"
      attributes.merge!(reason: nil, core_version: nil, tested_at: nil)
    end
    release.update!(attributes.transform_keys { |field| "#{prefix}_#{field}" })
    release
  end
end
