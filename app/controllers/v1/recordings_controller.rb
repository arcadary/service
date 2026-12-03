module V1
  class RecordingsController < ApiController
    rescue_from Recording::NotFound, with: -> { render_error("not_found", status: :not_found) }

    before_action :set_recording
    before_action -> { answer_not_modified(record: @recording, version: RecordingDecorator::DOC_VERSION, shared_max_age: 1.day) }

    def show
      render json: RecordingDecorator.decorate(@recording)
    end

    private
      def set_recording
        @recording = RecordingService.find_by(public_id: params[:public_id].to_s)
        response.set_header("Cache-Tag", GameCachePurgeService.tag(game_id: @recording.video.game.public_id))
      end
  end
end
