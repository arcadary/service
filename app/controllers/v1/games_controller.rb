module V1
  class GamesController < ApiController
    rescue_from Game::NotFound, with: -> { render_error("not_found", status: :not_found) }

    before_action :set_game
    before_action -> { answer_not_modified(record: @game, version: GameDecorator::DOC_VERSION, shared_max_age: 1.day) }

    def show
      render json: GameDecorator.decorate(@game)
    end

    private
      def set_game
        @game = CatalogService.game(public_id: params[:public_id].to_s)
        response.set_header("Cache-Tag", GameCachePurgeService.tag(game_id: @game.public_id))
      end
  end
end
