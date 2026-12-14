class CatalogService
  ORIGIN = "https://api.arcadary.org"

  def self.game(public_id:)
    game = Game.includes(:pictures, { videos: :file }, releases: [ :controller_profile, { files: :videos, recordings: :video, shared_disks: :file } ]).find_by(public_id: public_id)
    raise Game::NotFound unless game

    game
  end

  def self.file(sha1:)
    raise CatalogFile::InvalidSha1 unless CatalogFile::SHA1.match?(sha1)

    file = CatalogFile.includes(release: :game).find_by(sha1: sha1)
    raise CatalogFile::NotFound unless file

    file
  end

  def self.release(id:)
    release = Release.includes(:game, :controller_profile, files: :videos, recordings: :video, shared_disks: :file).find_by(id: id)
    raise Release::NotFound unless release

    release
  end

  def self.game_url(public_id:)
    "#{ORIGIN}/v1/games/#{public_id}.json"
  end

  def self.file_url(sha1:)
    "#{ORIGIN}/v1/files/#{sha1}.json"
  end
end
