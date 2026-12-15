module Admin
  class GameEditsController < BaseController
    ADD_FILE = %i[sha1 status note size disk_number move_conflict].freeze

    rescue_from Game::NotFound, with: :show_not_found
    rescue_from GameEditorService::StaleDraft, with: :show_stale_draft
    rescue_from GameEditorService::InvalidDraft, GameEditorService::FileConflict, with: :show_draft_error
    rescue_from ActiveRecord::RecordInvalid, with: :show_validation_error
    rescue_from ActiveRecord::RecordNotUnique, with: -> { show_error("That catalog entry already exists.", status: :conflict) }
    rescue_from CatalogFile::Shared, with: -> { show_error("Clear this file's shared disk references before moving it.") }
    rescue_from Video::TargetMismatch, with: -> { show_error("This SHA-1 has a video on its current game and cannot move to another game or system.") }
    rescue_from CatalogFile::HasRecordings, with: -> { show_error("This SHA-1 has a recording checked with it. Remove the recording before moving it.") }
    rescue_from Release::HasRecordings, with: -> { show_error("A recording uses this Amiga release's Kickstart, disk setup and button actions. Remove the recording before changing them.") }
    rescue_from Video::InvalidInput, with: -> { show_error("The video position must be within the list.") }
    rescue_from Video::InvalidChapters, with: -> { show_error("Chapters need increasing start times within the video and a title on each line.") }
    rescue_from CatalogFile::InvalidSha1, with: -> { show_error("Enter a 40-digit hexadecimal SHA-1.") }
    rescue_from Release::NotFound, CatalogFile::NotFound, Picture::NotFound, Video::NotFound,
      with: -> { show_error("A selected release, SHA-1, picture or video could not be found.") }

    before_action :set_game
    before_action :set_draft, only: :review
    before_action :set_purge_receipt, only: :show

    def show
    end

    def review
      @review = GameEditorService.review(game: @game, draft: @draft, version: params[:version].to_s, actor: authenticated_actor)
      render :show
    end

    def publish
      result = GameEditorService.publish(game: @game, token: params[:review_token].to_s, actor: authenticated_actor)
      redirect_to admin_game_path(result.game_id, purge: result.purge_receipt), status: :see_other, notice: "Changes published"
    end

    private
      def set_game
        @game = params[:game_id] ? CatalogService.game(public_id: params[:game_id].to_s) : Game.new
        @draft = {}
        @active_tab = params[:tab].to_s.presence_in(%w[facts pictures releases videos]) || "facts"
      end

      def set_draft
        @draft = params.fetch(:draft, ActionController::Parameters.new).permit(
          :public_id, :preferred_system,
          facts: GameEditorService::FACTS, titles: [ :language, :title ], preferred_releases: {},
          controller_profile: [ :system, :name, { bindings: ControllerProfile::PAD_INPUTS.keys, release_ids: [] } ],
          new_release: [ :system, *GameEditorService::RELEASE_FIELDS, { add_file: ADD_FILE } ],
          releases: [ *GameEditorService::RELEASE_FIELDS, :shared_disks, { add_file: ADD_FILE, moves: [ :destination, :disk_number ], input_overrides: InputOverrides.settings.keys } ],
          pictures: [ :position, :remove ],
          videos: [ :title, :position, :chapters, :is_sample ]
        ).to_h.deep_symbolize_keys
      end

      def set_purge_receipt
        @purge_receipt = params[:purge].to_s
        return if @purge_receipt.blank?

        @purge_state = CatalogPublishPurgeService.status(game_id: @game.public_id, receipt: @purge_receipt)
      rescue CatalogPublishPurgeService::NotFound
        @purge_receipt = nil
      end

      def show_not_found
        render :not_found, status: :not_found
      end

      def show_stale_draft
        @draft = {}
        show_error("The game changed or the review expired. Review the current values and try again.", status: :conflict)
      end

      def show_draft_error(error)
        show_error(error.message, status: error.is_a?(GameEditorService::FileConflict) ? :conflict : :unprocessable_content)
      end

      def show_validation_error(error)
        show_error(error.record.errors.full_messages.to_sentence)
      end

      def show_error(message, status: :unprocessable_content)
        @error = message
        render :show, status: status
      end
  end
end
