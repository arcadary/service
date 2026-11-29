module Admin
  class GamesController < BaseController
    rescue_from GameBrowserService::Unavailable, with: :show_unavailable

    before_action :set_filters

    def index
      @page = GameBrowserService.find(**@filters, page: params[:page].to_i)
    end

    private
      def set_filters
        filters = params.permit(:query, :system, :verification, :missing, :sort, :direction)
        @filters = {
          query: filters[:query].to_s.strip.first(200), system: filters[:system].to_s,
          verification: filters[:verification].to_s, missing: filters[:missing].to_s,
          sort: filters[:sort].presence_in(GameBrowserService::SORTS.keys) || "title",
          direction: filters[:direction] == "desc" ? "desc" : "asc"
        }
      end

      def show_unavailable
        render :index, status: :service_unavailable
      end
  end
end
