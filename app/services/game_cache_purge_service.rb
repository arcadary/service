require "timeout"

class GameCachePurgeService
  BATCH_SIZE = 100
  COOLDOWN = 20.seconds
  REQUEST_TIMEOUT = 90.seconds
  REQUEST_LEASE = REQUEST_TIMEOUT + COOLDOWN + 10.seconds

  def self.tag(game_id:)
    "game-#{game_id}"
  end

  def self.mark(game_id:)
    return unless Rails.application.config.x.cdn_purge

    GameCachePurge.upsert({ game_id: game_id, generation: SecureRandom.uuid, created_at: Time.current },
      unique_by: :game_id, update_only: :generation)
  end

  def self.flush
    return unless Rails.application.config.x.cdn_purge

    batch = GameCachePurge.order(:created_at, :id).limit(BATCH_SIZE).pluck(:game_id, :generation)
    return if batch.empty?

    window = GameCachePurgeWindow.find_or_create_by!(id: 1)
    now = Time.current
    reservation = reserve(window: window, now: now)
    return unless reservation

    purge(batch: batch, window: window, reservation: reservation, next_minute: now.beginning_of_minute + 1.minute)
  end

  def self.reserve(window:, now:)
    reservation = SecureRandom.uuid
    updated = GameCachePurgeWindow.where(id: window.id).where("next_request_at IS NULL OR next_request_at <= ?", now)
      .update_all(next_request_at: now + REQUEST_LEASE, reservation: reservation)
    reservation if updated == 1
  end
  private_class_method :reserve

  def self.purge(batch:, window:, reservation:, next_minute:)
    tags = batch.map { |game_id, _| tag(game_id: game_id) }
    Timeout.timeout(REQUEST_TIMEOUT, CdnService::PurgeFailed) { CdnService.purge(tags: tags) }
    GameCachePurge.where(generation: batch.map(&:last)).delete_all
  ensure
    GameCachePurgeWindow.where(id: window.id, reservation: reservation)
      .update_all(next_request_at: [ next_minute, Time.current + COOLDOWN ].max, reservation: nil)
  end
  private_class_method :purge
end
