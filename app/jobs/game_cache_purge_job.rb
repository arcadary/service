class GameCachePurgeJob < ApplicationJob
  queue_as :game_cache_purge
  limits_concurrency to: 1, key: "game-cache-purge", on_conflict: :discard
  retry_on CdnService::PurgeFailed, wait: :polynomially_longer, attempts: 12

  def perform
    GameCachePurgeService.flush
  end
end
