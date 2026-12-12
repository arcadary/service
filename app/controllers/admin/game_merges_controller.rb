module Admin
  class GameMergesController < BaseController
    CONFLICTS = {
      "same_game" => "Choose a different game to merge into.",
      "poster" => "Both games have a poster. Remove one first.",
      "landscape" => "Both games have a landscape. Remove one first.",
      "picture" => "Both games have the same picture. Remove one first.",
      "video" => "Both games have a video on the same system. Choose which video to keep before merging.",
      "preferred_release" => "Both games prefer a release on the same system. Clear one first.",
      "controller_profile" => "Both games have a controller profile with the same name.",
      "controls" => "The games have different control labels. Clear one set first."
    }.freeze

    rescue_from Game::NotFound, with: -> { render "admin/game_edits/not_found", status: :not_found }
    rescue_from Game::MergeConflict, with: :show_conflict

    before_action :set_games

    def show
    end

    def create
      GameMergeService.merge(source_id: @game.public_id, target_id: params[:target_id].to_s)
      redirect_to admin_game_path(params[:target_id].to_s), status: :see_other, notice: "#{@game.title} merged"
    end

    private
      def set_games
        @game = CatalogService.game(public_id: params[:game_id].to_s)
        @query = params.fetch(:query, @game.title).to_s.strip.first(200)
        @candidates = AdminUploadsService.games(game_query: @query).where.not(id: @game.id)
        @target = CatalogService.game(public_id: params[:target_id].to_s) if params[:target_id].present?
        @conflicts = @target ? GameMergeService.conflicts(source: @game, target: @target) : []
      end

      def show_conflict(error)
        @conflicts = [ error.message ]
        render :show, status: :conflict
      end
  end
end
