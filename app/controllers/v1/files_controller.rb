module V1
  class FilesController < ApiController
    rescue_from CatalogFile::InvalidSha1, with: -> { render_error("invalid_sha1", status: :bad_request) }
    rescue_from CatalogFile::NotFound, with: :file_not_found

    before_action :set_file
    before_action -> { expires_in 0, public: true, "s-maxage": 1.week.to_i }

    def show
      render json: FileLookupDecorator.decorate(@file)
    end

    private
      def set_file
        @file = CatalogService.file(sha1: params[:sha1].to_s)
        response.set_header("Cache-Tag", GameCachePurgeService.tag(game_id: @file.release.game.public_id))
      end

      def file_not_found
        render_error("not_found", status: :not_found, cache_control: "public, max-age=0, s-maxage=3600")
      end
  end
end
