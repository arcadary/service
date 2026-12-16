class GameEditorService
  class InvalidDraft < StandardError; end
  class StaleDraft < StandardError; end
  class FileConflict < StandardError; end

  FACTS = %i[title developer genre players about impact significance].freeze
  RELEASE_FIELDS = %i[dat_name region revision label year publisher kickstart disk_count amiga_drive_count mame_shortname].freeze
  TEXT_LIMIT = 300
  LINE_LIMIT = 3
  WHY_TEXT_LIMIT = 360
  WHY_LINE_LIMIT = 4
  Change = Data.define(:label, :before, :after)
  Review = Data.define(:changes, :urls, :token)
  Published = Data.define(:game_id, :purge_receipt)

  def self.version(game:)
    game.persisted? ? game.updated_at.utc.iso8601(6) : "new"
  end

  def self.update_verification(game_id:, release_id:, version:, layer:, status:, reason:)
    prefix = Release::VERIFICATION_LAYERS.fetch(layer.to_sym) { raise InvalidDraft, "Choose a verification layer." }
    raise InvalidDraft, "Choose a verification result." unless Release::VERIFICATION_STATUSES.include?(status)

    reason = status == "attention" ? reason.strip.presence : nil
    raise InvalidDraft, "Enter a public reason for Needs attention." if status == "attention" && reason.nil?

    game = Game.find_by(public_id: game_id) || raise(Release::NotFound)
    game.with_lock do
      raise StaleDraft unless self.version(game: game) == version

      release = game.releases.find_by(id: release_id) || raise(Release::NotFound)
      raise InvalidDraft, "Register a SHA-1 before recording a play test." if status != "unknown" && !release.files.exists?

      attributes = { "#{prefix}_status" => status, "#{prefix}_reason" => reason }
      if release.public_send("#{prefix}_status") != status
        attributes.merge!("#{prefix}_core_version" => nil, "#{prefix}_tested_at" => nil)
      end
      release.update!(attributes)
      self.version(game: release.game)
    end
  end

  def self.review(game:, draft:, version:, actor:)
    editor = new(game: game, draft: draft, version: version)
    Game.transaction(requires_new: true) do
      editor.apply
      raise ActiveRecord::Rollback
    end
    editor.build_review(actor: actor)
  end

  def self.publish(game:, token:, actor:)
    id, version, draft, expected = verifier.verify(token, purpose: review_purpose(actor: actor))
    raise StaleDraft unless id == game.public_id

    editor = new(game: game, draft: draft.deep_symbolize_keys, version: version)
    Game.transaction(requires_new: true) do
      editor.apply
      raise StaleDraft unless editor.fingerprint == expected
    end
    receipt = CatalogPublishPurgeService.start(game_id: editor.game_id, files: editor.urls, pictures: editor.removed_pictures)
    Published.new(game_id: editor.game_id, purge_receipt: receipt)
  rescue ActiveSupport::MessageVerifier::InvalidSignature
    raise StaleDraft
  end

  def self.shared_disk_text(disks:)
    disks.map { |disk| "#{disk.fetch('disk_number')} #{disk.fetch('sha1')}" }.join("\n")
  end

  def self.verifier
    Rails.application.message_verifier(:admin_catalog)
  end

  def self.review_purpose(actor:)
    "catalog-review:#{Digest::SHA256.hexdigest(actor)}"
  end

  def initialize(game:, draft:, version:)
    @game = game
    @draft = draft
    @version = version
    @changes = []
    @game_ids = []
    @checksums = []
    @removed_pictures = []
  end

  attr_reader :removed_pictures

  def apply
    @game.reload if @game.persisted?
    raise StaleDraft unless self.class.version(game: @game) == @version

    edit_facts
    edit_releases
    edit_preferred_releases
    edit_preferred_system if @draft.key?(:preferred_system)
    edit_controller_profile if @draft.key?(:controller_profile)
    edit_pictures
    edit_videos
    raise InvalidDraft, "Change at least one field before reviewing." if @changes.empty?

    @game_ids << game_id
  end

  def game_id
    @edited_game.public_id
  end

  def urls
    @game_ids.uniq.map { |id| CatalogService.game_url(public_id: id) } +
      @checksums.uniq.map { |sha1| CatalogService.file_url(sha1: sha1) } +
      removed_pictures.map { |key| StorageConfigurationService.media_url(key: key) }
  end

  def fingerprint
    Digest::SHA256.hexdigest([ @changes.map(&:to_h), urls ].to_json)
  end

  def build_review(actor:)
    token = self.class.verifier.generate([ @game.public_id, @version, @draft.deep_stringify_keys, fingerprint ],
      purpose: self.class.review_purpose(actor: actor), expires_in: 1.hour)
    Review.new(changes: @changes, urls: urls, token: token)
  end

  private
    def edit_facts
      attributes = normalized(@draft.fetch(:facts, {}), record: @game, fields: FACTS)
      validate_text(attributes: attributes)
      attributes[:titles] = titles if @draft.key?(:titles) && titles != @game.titles
      if @game.new_record?
        attributes[:public_id] = @draft[:public_id].to_s.strip
        @edited_game = CatalogEditService.create_game(attributes: attributes)
        record_changes(before: @game, after: @edited_game, fields: [ :public_id, *attributes.keys.excluding(:public_id) ])
      else
        @edited_game = attributes.empty? ? @game : CatalogEditService.game(id: @game.public_id, attributes: attributes)
        record_changes(before: @game, after: @edited_game, fields: attributes.keys)
      end
    end

    def titles
      rows = @draft.fetch(:titles).map { |row| [ row[:language].to_s.strip, row[:title].to_s.strip ] }.reject { |_, title| title.empty? }
      raise InvalidDraft, "Use each alternative title language once." if rows.uniq(&:first).size < rows.size

      rows.to_h
    end

    def validate_text(attributes:)
      about = attributes.fetch(:about, @game.about).to_s
      why = %i[impact significance].filter_map { |field| attributes.fetch(field, @game.public_send(field)) }.join(" ")
      check_text(label: "About", text: about) if attributes.key?(:about)
      check_text(label: "Why it matters", text: why, characters: WHY_TEXT_LIMIT, lines: WHY_LINE_LIMIT) if attributes.key?(:impact) || attributes.key?(:significance)
    end

    def check_text(label:, text:, characters: TEXT_LIMIT, lines: LINE_LIMIT)
      return if text.length <= characters && text.lines.size <= lines

      raise InvalidDraft, "#{label} must be at most #{characters} characters and #{lines} lines."
    end

    def edit_preferred_releases
      @draft.fetch(:preferred_releases, {}).each do |system, id|
        releases = @edited_game.releases.where(system: system.to_s)
        current = releases.find_by(preferred: true)
        selected = releases.find(integer(value: id, label: "Preferred release ID")) unless id == ""
        next if current == selected

        CatalogEditService.release(id: (selected || current).id, attributes: { preferred: selected.present? })
        compare(label: "Preferred #{Release.system_label(system.to_s)} release", before: current&.dat_name, after: selected&.dat_name)
      end
    rescue ActiveRecord::RecordNotFound
      raise Release::NotFound
    end

    def edit_preferred_system
      before = @edited_game.preferred_system
      after = @draft.fetch(:preferred_system).presence
      return if before == after

      CatalogEditService.game(id: @edited_game.public_id, attributes: { preferred_system: after })
      compare(label: "Preferred system", before: before && Release.system_label(before), after: after && Release.system_label(after))
    end

    def edit_controller_profile
      input = @draft.fetch(:controller_profile)
      system = input[:system].to_s
      name = input[:name].to_s.strip
      previous = @edited_game.controller_profiles.find_by(system: system, name: name)
      old_bindings = previous&.bindings || {}
      releases = @edited_game.releases.where(system: system).includes(:controller_profile).to_a
      before = releases.to_h { |release| [ release.id, release.controller_profile&.name ] }
      ids = Array(input[:release_ids]).compact_blank
      bindings = input.fetch(:bindings, {}).compact_blank
      profile = ControllerProfileService.save(game: @edited_game, system: system, name: name, bindings: bindings, release_ids: ids)
      compare(label: "Controller profile", before: previous&.name, after: profile.name)
      ControllerProfile::PAD_INPUTS.each do |key, label|
        compare(label: "#{name} · #{label}", before: old_bindings[key], after: profile.bindings[key])
      end
      releases.each do |release|
        after = release.reload.controller_profile&.name
        compare(label: release.dat_name, before: before[release.id], after: after)
      end
    end

    def edit_releases
      @draft.fetch(:releases, {}).each do |id, input|
        release = @edited_game.releases.find_by(id: id.to_s)
        raise Release::NotFound unless release

        edit_release(release: release, input: input)
      end
      input = @draft.fetch(:new_release, {})
      return if input.except(:add_file, :system).values.all?(&:blank?) && input.dig(:add_file, :sha1).blank?

      system = input[:system].presence || "nes"
      raise InvalidDraft, "Choose a supported system." unless Release::SYSTEMS.key?(system)
      attributes = normalized(input, record: Release.new, fields: RELEASE_FIELDS)
      release = CatalogEditService.create_release(game_id: game_id, attributes: attributes.merge(system: system))
      record_changes(before: Release.new, after: release, fields: [ :system, *attributes.keys, :kickstart ].uniq, label: "New release")
      add_file(release: release, input: input[:add_file]) if input.dig(:add_file, :sha1).present?
    end

    def edit_release(release:, input:)
      attributes = normalized(input, record: release, fields: RELEASE_FIELDS.excluding(:dat_name))
      overrides = changed_input_overrides(release: release, input: input.fetch(:input_overrides, {}))
      attributes[:input_overrides] = overrides if overrides.any?
      before_shared_disks = ReleaseDecorator.shared_disks(release)
      if input.key?(:shared_disks)
        shared_disks = parse_shared_disks(text: input.fetch(:shared_disks))
        attributes[:shared_disks] = shared_disks if shared_disks != before_shared_disks
      end
      label = release.dat_name
      if attributes.any?
        changed = CatalogEditService.release(id: release.id, attributes: attributes)
        record_changes(before: release, after: changed, fields: attributes.keys.excluding(:input_overrides, :shared_disks), label: label)
        if attributes.key?(:shared_disks)
          after_shared_disks = ReleaseDecorator.shared_disks(changed)
          compare(label: "#{label} · Shared secondary disks", before: self.class.shared_disk_text(disks: before_shared_disks),
            after: self.class.shared_disk_text(disks: after_shared_disks))
        end
        record_input_override_changes(before: release, after: changed, settings: overrides.keys)
        @checksums.concat(release.files.map(&:sha1)) if (attributes.keys.map(&:to_s) & Release::LOOKUP_FIELDS).any?
      end

      add_file(release: release, input: input[:add_file]) if input.dig(:add_file, :sha1).present?
      input.fetch(:moves, {}).each do |id, move|
        next if move[:destination].blank?

        file = release.files.find_by(id: id.to_s)
        raise CatalogFile::NotFound unless file

        move_file(file: file, to: move[:destination], disk_number: integer(value: move[:disk_number], label: "Disk number"))
      end
    end

    def parse_shared_disks(text:)
      text.lines.map(&:strip).reject(&:empty?).map do |line|
        match = /\A(\d+)\s+([0-9a-f]{40})\z/i.match(line)
        raise InvalidDraft, "Enter one disk number and a 40-digit hexadecimal SHA-1 per line." unless match

        { "disk_number" => match[1].to_i, "sha1" => match[2].downcase }
      end.sort_by { |disk| [ disk.fetch("disk_number"), disk.fetch("sha1") ] }
    end

    def changed_input_overrides(release:, input:)
      input.to_h { |setting, value| [ setting.to_s, value.to_s.strip.presence ] }
        .reject { |setting, value| release.input_overrides[setting] == value }
    end

    def record_input_override_changes(before:, after:, settings:)
      system = before.system
      settings.each do |setting|
        values = [ before, after ].map { |release| InputOverrides.value_label(system: system, setting: setting, value: release.input_overrides[setting]) }
        compare(label: "#{before.dat_name} · #{InputOverrides.setting_label(system: system, setting: setting)}", before: values.first, after: values.last)
      end
    end

    def add_file(release:, input:)
      sha1 = input.fetch(:sha1).strip.downcase
      disk_number = integer(value: input[:disk_number], label: "Disk number")
      existing = CatalogFile.find_by(sha1: sha1)
      if existing
        owner = "#{existing.release.game.title} · #{existing.release.dat_name}"
        if existing.release_id != release.id && input[:move_conflict] == "1"
          move_file(file: existing, to: release.id, disk_number: disk_number)
        else
          raise FileConflict, "This SHA-1 belongs to #{owner} (release #{existing.release_id})."
        end
      else
        file = CatalogEditService.add_file(release_id: release.id, sha1: sha1, status: input[:status],
          note: input[:note].to_s.strip, size: integer(value: input[:size], label: "File size"), disk_number: disk_number)
        @changes << Change.new(label: "Add SHA-1 to #{release.dat_name}", before: nil,
          after: [ file.sha1, file.status, file.note, ("Disk #{file.disk_number}" if file.disk_number), ("#{file.size} bytes" if file.size) ].compact.join(" · "))
        @checksums << sha1
      end
    end

    def move_file(file:, to:, disk_number:)
      target = CatalogService.release(id: integer(value: to, label: "Destination release"))
      return if target.id == file.release_id

      source = file.release
      CatalogEditService.move_file(sha1: file.sha1, release_id: target.id, disk_number: disk_number)
      @game_ids.concat([ source.game.public_id, target.game.public_id ])
      @checksums << file.sha1
      @changes << Change.new(label: "Move #{file.sha1}", before: "#{source.game.title} · #{source.dat_name}",
        after: "#{target.game.title} · #{target.dat_name}")
    end

    def edit_pictures
      pictures = @edited_game.pictures.to_a
      input = @draft.fetch(:pictures, {})
      removed = pictures.select { |picture| input.dig(picture.id.to_s.to_sym, :remove) == "1" }
      removed.each do |picture|
        @removed_pictures << ScreenshotService.remove(picture_id: picture.id, cleanup: false).storage_key
        @changes << Change.new(label: "Picture ##{picture.id}", before: "#{picture.kind.humanize}#{" screenshot" unless picture.artwork?} · #{picture.licence}", after: "Removed")
      end

      (pictures - removed).group_by { |picture| [ picture.system, picture.kind ] }.each_value do |group|
        order = group.to_h do |picture|
          position = input.dig(picture.id.to_s.to_sym, :position)
          [ picture, integer(value: position, label: "Picture position") || picture.position ]
        end
        next if order.all? { |picture, position| picture.position == position }

        records = group.sort_by { |picture| order.fetch(picture) }
        positions = group.to_h { |picture| [ picture.id, picture.position ] }
        MediaOrderingService.arrange(records: records)
        records.each { |picture| compare(label: "Picture ##{picture.id} position", before: positions.fetch(picture.id), after: picture.position) }
      end
    end

    def edit_videos
      videos = @edited_game.videos.index_by(&:id)
      updates = @draft.fetch(:videos, {})
      return if updates.empty?

      updates.each do |id, input|
        video = videos.fetch(id.to_s.to_i) { raise Video::NotFound }
        attributes = normalized(input, record: video, fields: %i[title position is_sample])
        raise InvalidDraft, "Enter a video title." if attributes.key?(:title) && attributes[:title].nil?
        raise InvalidDraft, "Enter a video position." if attributes.key?(:position) && attributes[:position].nil?

        if attributes.key?(:is_sample) && !%w[true false].include?(attributes[:is_sample])
          raise InvalidDraft, "Choose a video type."
        end

        if input[:chapters] && input[:chapters].strip != VideoChaptersService.editor_text(chapters: video.chapters)
          chapters = VideoChaptersService.parse_editor(text: input[:chapters], duration: video.duration)
          unless chapters.pluck("start") == video.chapters.pluck("start")
            raise InvalidDraft, "Replace the video package to change chapter starts or add or remove chapters."
          end
          attributes[:chapters] = chapters
        end
        next if attributes.empty?

        changed = VideoService.update(video_id: video.public_id, **attributes)
        record_changes(before: video, after: changed, fields: attributes.keys.excluding(:position), label: video.title)
      end
      Video.where(id: videos.keys).order(:id).each do |video|
        record_changes(before: videos.fetch(video.id), after: video, fields: [ :position ], label: video.title)
      end
    end

    def normalized(input, record:, fields:)
      input.slice(*fields).each_with_object({}) do |(field, value), attributes|
        next if record.public_send(field).to_s == value

        text = value.strip.presence
        text = integer(value: text, label: field.to_s.humanize) if %i[players year position disk_count amiga_drive_count].include?(field)
        attributes[field] = text unless record.public_send(field) == text
      end
    end

    def integer(value:, label:)
      return if value.blank?

      Integer(value.to_s, 10)
    rescue ArgumentError
      raise InvalidDraft, "#{label} must be a whole number."
    end

    def record_changes(before:, after:, fields:, label: nil)
      fields.each do |field|
        name = [ label, field.to_s.humanize ].compact.join(" · ")
        compare(label: name, before: before.public_send(field), after: after.public_send(field))
      end
    end

    def compare(label:, before:, after:)
      @changes << Change.new(label: label, before: before, after: after) unless before == after
    end
end
