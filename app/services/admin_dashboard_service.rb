class AdminDashboardService
  Dashboard = Data.define(:counts, :missing, :untested, :waiting, :recent_games)

  def self.load
    Dashboard.new(
      counts: { "Games" => Game.count, "Releases" => Release.count, "SHA-1s" => CatalogFile.count, "Videos" => Video.count },
      missing: GameBrowserService::MISSING.map { |field, label| [ field, label, GameBrowserService.with_missing(Game.all, field: field).count ] },
      untested: GameBrowserService::DEVICES.map { |device, label| [ device, label, GameBrowserService.by_verification(Game.all, device: device, status: "unknown").count ] },
      waiting: Upload.where(state: "confirmed").where("expires_at > ?", Time.current).count,
      recent_games: Game.order(updated_at: :desc, id: :desc).limit(5)
    )
  end
end
