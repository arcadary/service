class AdminGameSummaryDecorator
  attr_reader :game

  delegate :title, :public_id, :updated_at, :year, to: :game

  def initialize(game)
    @game = game
  end

  def cover_url
    picture = game.cover
    StorageConfigurationService.media_url(key: picture.storage_key) if picture
  end

  def system_labels
    game.releases.map(&:system_label).uniq
  end

  def release_count
    game.releases.size
  end

  def file_count
    game.releases.sum { |release| release.files.size }
  end

  def picture_count
    game.pictures.size
  end

  def video_count
    game.videos.size
  end

  def status(device:, system: nil)
    releases = game.releases
    releases = releases.select { |release| release.system == system } if Release::SYSTEMS.key?(system)
    statuses = releases.map { |release| release.public_send("#{device}_status") }.uniq
    statuses.size > 1 ? "mixed" : statuses.first || "unknown"
  end

  def about?
    game.about.present?
  end

  def significance?
    game.impact.present? || game.significance.present?
  end
end
