module Admin
  class GamePurgesController < BaseController
    rescue_from CatalogPublishPurgeService::NotFound, with: -> { head :not_found }

    def show
      render plain: CatalogPublishPurgeService.status(game_id: params[:game_id].to_s, receipt: params[:receipt].to_s)
    end

    def create
      CatalogPublishPurgeService.retry(game_id: params[:game_id].to_s, receipt: params[:receipt].to_s)
      redirect_to admin_game_path(params[:game_id], purge: params[:receipt]), status: :see_other
    end
  end
end
