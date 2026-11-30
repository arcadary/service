module V1
  class VideoUploadsController < ApiController
    rescue_from Video::NotFound, with: -> { render_error("not_found", status: :not_found) }

    before_action :set_game_id
    before_action -> { expires_in 0, public: true, "s-maxage": 1.day.to_i }

    def show
      render json: { game_id: @game_id }
    end

    private
      def set_game_id
        @game_id = VideoService.game_id_for_upload(upload_id: params[:upload_id].to_s)
        response.set_header("Cache-Tag", GameCachePurgeService.tag(game_id: @game_id))
      end
  end
end
