module Admin
  class UploadsController < BaseController
    rescue_from Upload::NotFound, with: -> { show_list_error("Upload not found.", status: :not_found) }
    rescue_from Upload::Expired, with: -> { show_list_error("This upload has expired.", status: :gone) }
    rescue_from AdminUploadsService::NotReady, Upload::Conflict, with: -> { show_list_error("This upload is no longer ready to attach.", status: :conflict) }
    rescue_from ActiveRecord::RecordInvalid, with: :show_validation_error
    rescue_from Release::NotFound, CatalogFile::InvalidSha1, CatalogFile::NotFound, AdminUploadsService::InvalidTarget,
      with: -> { show_attach_error("Choose a supported release or its recorded file.") }
    rescue_from Game::NotFound, with: -> { show_attach_error("Choose the game this artwork belongs to.") }
    rescue_from Picture::TargetMismatch, with: -> { show_attach_error("This screenshot is already attached to another system for this game.") }
    rescue_from Upload::InvalidInput, with: -> { show_attach_error("Choose a picture kind that fits the image and enter its licence.") }
    rescue_from Upload::Rejected, Picture::InvalidImage, with: -> { show_attach_error("The checked media is no longer valid.") }
    rescue_from Video::AlreadyExists, with: -> { show_attach_error("This game already has a video on this system. Replace it using its video ID in MCP.", status: :conflict) }
    rescue_from Video::InvalidInput, AdminUploadsService::InvalidPosition, with: -> { show_attach_error("Enter a title and a valid position within the video list.") }
    rescue_from Upload::StorageDisabled, Upload::StorageUnavailable, Picture::StorageUnavailable, Video::StorageUnavailable,
      with: -> { show_attach_error("Media storage is unavailable. Try again.", status: :service_unavailable) }

    before_action :set_list, except: :preview
    before_action :set_sheet, only: :show

    def index
    end

    def show
      render :index
    end

    def preview
      image = AdminUploadsService.preview(upload_id: params[:upload_id].to_s)
      send_data image.fetch(:bytes), type: image.fetch(:content_type), disposition: "inline"
    end

    def attach
      media = AdminUploadsService.attach(upload_id: params[:upload_id].to_s, actor: authenticated_actor, **attachment)
      redirect_to admin_game_path(media.game.public_id, anchor: media.is_a?(Picture) ? "pictures" : "videos"),
        status: :see_other, notice: "Upload attached and published"
    end

    private
      def set_list
        @tab = params[:state].to_s.presence_in(AdminUploadsService::TABS) || "waiting"
        @query = params[:query].to_s.strip.first(200)
        @game_query = params[:game].to_s.strip.first(200)
        @listing = AdminUploadsService.list(tab: @tab, query: @query, page: params[:page].to_s.to_i)
      end

      def set_sheet
        @upload = AdminUploadsService.ready(upload_id: params[:upload_id].to_s)
        @targets = AdminUploadsService.targets(game_query: @game_query)
        @games = AdminUploadsService.games(game_query: @game_query) if @upload.kind == "screenshot"
      end

      def attachment
        @attachment = params.permit(:game_id, :release_id, :kind, :licence, :sha1, :title, :position, :is_sample)
        {
          game_id: @attachment[:game_id].to_s, release_id: @attachment[:release_id].to_s, kind: @attachment[:kind].to_s, licence: @attachment[:licence].to_s.strip,
          sha1: @attachment[:sha1].to_s.strip, title: @attachment[:title].to_s.strip,
          position: @attachment[:position].to_s, is_sample: @attachment[:is_sample] == "true"
        }
      end

      def show_validation_error(error)
        show_attach_error(error.record.errors.full_messages.to_sentence)
      end

      def show_attach_error(message, status: :unprocessable_content)
        set_sheet unless action_name == "preview"
        show_list_error(message, status: status)
      rescue Upload::NotFound, Upload::Expired, AdminUploadsService::NotReady
        show_list_error(message, status: status)
      end

      def show_list_error(message, status:)
        return head status if action_name == "preview"

        @error = message
        render :index, status: status
      end
  end
end
