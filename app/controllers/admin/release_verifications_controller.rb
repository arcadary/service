module Admin
  class ReleaseVerificationsController < BaseController
    rescue_from Release::NotFound, with: -> { render json: { error: "Release not found." }, status: :not_found }
    rescue_from GameEditorService::StaleDraft, with: -> { render json: { error: "This game changed. Reload before saving." }, status: :conflict }
    rescue_from GameEditorService::InvalidDraft, with: :render_invalid

    def update
      version = GameEditorService.update_verification(game_id: params[:game_id].to_s, release_id: params[:release_id].to_s,
        version: params[:version].to_s, layer: params[:layer].to_s, status: params[:status].to_s, reason: params[:reason].to_s)
      render json: { version: version }
    end

    private
      def render_invalid(error)
        render json: { error: error.message }, status: :unprocessable_content
      end
  end
end
