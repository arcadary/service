require "timeout"

class GameCachePurgeService
  BATCH_SIZE = 100
  BATCH_WAIT = 10.seconds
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
    ActiveRecord.after_all_transactions_commit { GameCachePurgeJob.perform_later }
  end

  def self.flush
    return unless Rails.application.config.x.cdn_purge

    first_pending_at = GameCachePurge.minimum(:created_at)
    return unless first_pending_at

    wait_until(first_pending_at + BATCH_WAIT)
    window = GameCachePurgeWindow.find_or_create_by!(id: 1)
    loop do
      return unless GameCachePurge.exists?

      wait_until(window.reload.next_request_at)
      batch = GameCachePurge.order(:created_at, :id).limit(BATCH_SIZE).pluck(:game_id, :generation)
      return if batch.empty?

      reservation = reserve(window: window)
      next unless reservation

      purge(batch: batch, window: window, reservation: reservation)
      wait_until(window.reload.next_request_at)
    end
  end

  def self.reserve(window:)
    now = Time.current
    reservation = SecureRandom.uuid
    updated = GameCachePurgeWindow.where(id: window.id).where("next_request_at IS NULL OR next_request_at <= ?", now)
      .update_all(next_request_at: now + REQUEST_LEASE, reservation: reservation)
    reservation if updated == 1
  end
  private_class_method :reserve

  def self.purge(batch:, window:, reservation:)
    tags = batch.map { |game_id, _| tag(game_id: game_id) }
    Timeout.timeout(REQUEST_TIMEOUT, CdnService::PurgeFailed) { CdnService.purge(tags: tags) }
    GameCachePurge.where(generation: batch.map(&:last)).delete_all
  ensure
    GameCachePurgeWindow.where(id: window.id, reservation: reservation)
      .update_all(next_request_at: Time.current + COOLDOWN, reservation: nil)
  end
  private_class_method :purge

  def self.wait_until(time)
    return unless time

    delay = time - Time.current
    sleep(delay) if delay.positive?
  end
  private_class_method :wait_until
end
