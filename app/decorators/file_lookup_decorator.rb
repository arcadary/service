class FileLookupDecorator
  def self.decorate(file)
    file.slice(:sha1, :status).merge(file.release.slice(:system, :region, :revision)).merge("game_id" => file.release.game.public_id)
  end
end
