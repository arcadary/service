class GameCachePurgeJob < ApplicationJob
  queue_as :game_cache_purge
  limits_concurrency to: 1, key: "game-cache-purge", on_conflict: :discard

  def perform
    GameCachePurgeService.flush
  end
end
