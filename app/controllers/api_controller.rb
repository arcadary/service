class ApiController < ActionController::API
  include ConditionalGet

  private
    def render_error(code, status:, cache_control: "no-store")
      response.headers["Cache-Control"] = cache_control
      render json: { error: code }, status: status
    end
end
