class UploadService
  DIGEST = %r{(?:\A|,)\s*sha-256=:([A-Za-z0-9+/]{43}=):\s*(?:,|\z)}
  CONTENT_RANGE = %r{\Abytes (\d{1,15})-(\d{1,15})/(\d{1,15})\z}
  HEAD_BYTES = 64.kilobytes
  KEPT = %w[requested receiving checking confirmed].freeze
  Part = Data.define(:offset, :length, :total, :whole) do
    def complete?
      offset + length == total
    end
  end

  def self.create(kind:)
    raise Upload::InvalidInput unless Upload::LIMITS.key?(kind)

    StorageConfigurationService.require_storage!
    Upload.create!(kind: kind, state: "requested", expires_at: Upload::LIFETIME.from_now)
  end

  def self.find_by(upload_id:)
    upload = Upload.find_by(public_id: upload_id.to_s)
    raise Upload::NotFound unless upload
    raise Upload::Expired if upload.expired?

    upload
  end

  def self.receive(upload_id:, name:, io:, content_type:, content_length:, digest:, content_range: nil)
    upload = find_by(upload_id: upload_id)
    raise Upload::Conflict unless Upload::RECEIVING.include?(upload.state)

    sha256 = sha256(digest: digest)
    unless UploadFile.valid_name?(name) && upload.limits.fetch(:content_types).include?(content_type) &&
        content_length.is_a?(Integer) && content_length.positive?
      raise Upload::Rejected
    end

    part = part(content_range: content_range, length: content_length)
    raise Upload::TooLarge if part.total > upload.limits.fetch(:file_bytes)
    raise Upload::PartTooLarge if part.length > Upload::PART_BYTES

    stored = upload.files.find_by(name: name)
    return resent(file: stored, io: io, part: part, sha256: sha256, content_type: content_type) if stored && part.whole

    continue!(upload: upload, file: stored, part: part, content_type: content_type)
    store(upload: upload, name: name, io: io, part: part, sha256: sha256, content_type: content_type)
  end

  def self.confirm(upload_id:)
    upload = find_by(upload_id: upload_id)
    return upload if %w[checking confirmed rejected].include?(upload.state)
    unless Upload.where(id: upload.id, state: "receiving").where.not(id: UploadFile.incomplete.select(:upload_id))
        .update_all(state: "checking", updated_at: Time.current) == 1
      raise upload.files.incomplete.exists? ? Upload::Incomplete : Upload::Conflict
    end

    UploadCheckJob.perform_later(upload.id)
    upload.reload
  end

  def self.check(upload:)
    upload.update!(state: "confirmed", media: handler(upload: upload).check(upload: upload))
  rescue Upload::Rejected => error
    UploadStorageService.delete(public_id: upload.public_id)
    upload.update!(state: "rejected", rejection_reason: error.message)
  rescue StandardError
    upload.update!(state: "receiving")
    raise
  end

  def self.use(upload_id:, kind:)
    upload = find_by(upload_id: upload_id)
    unless upload.kind == kind && Upload.where(id: upload.id, state: "confirmed").update_all(state: "used", updated_at: Time.current) == 1
      raise Upload::Conflict
    end

    begin
      result = yield upload
    rescue StandardError
      Upload.where(id: upload.id, state: "used").update_all(state: "confirmed")
      raise
    end
    UploadStorageService.delete(public_id: upload.public_id)
    result
  end

  def self.cleanup
    orphans = UploadStorageService.directories
    Upload.where(expires_at: ..Time.current).find_each do |upload|
      handler(upload: upload).expire(upload: upload)
      UploadStorageService.delete(public_id: upload.public_id)
      upload.destroy!
    end
    (orphans - Upload.pluck(:public_id)).each { |public_id| UploadStorageService.delete(public_id: public_id) }
  end

  def self.handler(upload:)
    { "screenshot" => ScreenshotService, "video" => PlaythroughService }.fetch(upload.kind)
  end
  private_class_method :handler

  def self.sha256(digest:)
    encoded = DIGEST.match(digest.to_s)&.[](1)
    raise Upload::Rejected unless encoded

    Base64.strict_decode64(encoded).unpack1("H*")
  rescue ArgumentError
    raise Upload::Rejected
  end
  private_class_method :sha256

  def self.part(content_range:, length:)
    return Part.new(offset: 0, length: length, total: length, whole: true) unless content_range

    first, last, total = CONTENT_RANGE.match(content_range)&.captures&.map(&:to_i)
    raise Upload::InvalidRange unless first && first <= last && last < total && last - first + 1 == length

    Part.new(offset: first, length: length, total: total, whole: false)
  end
  private_class_method :part

  def self.resent(file:, io:, part:, sha256:, content_type:)
    raise Upload::Conflict unless file.complete? && file.sha256 == sha256 && file.content_type == content_type
    raise Upload::Rejected unless stream(io: io, length: part.length) == sha256

    file
  end
  private_class_method :resent

  def self.continue!(upload:, file:, part:, content_type:)
    if file
      raise Upload::Conflict unless !part.whole && file.received_bytes == part.offset && file.byte_size == part.total &&
        file.content_type == content_type
    else
      raise Upload::Conflict unless part.offset.zero?

      require_room!(upload: upload, size: part.total)
    end
  end
  private_class_method :continue!

  def self.store(upload:, name:, io:, part:, sha256:, content_type:)
    UploadStorageService.lock(upload: upload, name: name) do |data|
      stored = upload.files.find_by(name: name)
      continue!(upload: upload, file: stored, part: part, content_type: content_type)
      UploadStorageService.write(file: data, offset: part.offset) do
        raise Upload::Rejected unless stream(io: io, length: part.length) { |chunk| data.write(chunk) } == sha256

        data.flush
        file_sha256 = complete!(upload: upload, file: stored, data: data, part: part, content_type: content_type) if part.complete?
        record(upload: upload, file: stored, name: name, part: part, sha256: file_sha256, content_type: content_type)
      end
    end
  end
  private_class_method :store

  def self.complete!(upload:, file:, data:, part:, content_type:)
    head = UploadStorageService.head(file: data, length: HEAD_BYTES)
    unless handler(upload: upload).file_type?(content_type: content_type, head: head, size: part.total)
      file&.destroy!
      raise Upload::Rejected
    end

    UploadStorageService.sha256(file: data)
  end
  private_class_method :complete!

  def self.require_room!(upload:, size:)
    limits = upload.limits
    raise Upload::TooLarge if upload.files.count >= limits.fetch(:files) || upload.files.sum(:byte_size) + size > limits.fetch(:upload_bytes)

    stored = UploadFile.joins(:upload).where(uploads: { state: KEPT }).sum(:byte_size)
    raise Upload::Full if stored + size > Upload::QUOTA_BYTES
  end
  private_class_method :require_room!

  def self.stream(io:, length:)
    digest = Digest::SHA256.new
    received = 0
    buffer = String.new
    while received <= length && read(io: io, length: [ UploadStorageService::CHUNK_BYTES, length + 1 - received ].min, buffer: buffer)
      received += buffer.bytesize
      digest.update(buffer)
      yield buffer if block_given?
    end
    raise Upload::Rejected unless received == length

    digest.hexdigest
  end
  private_class_method :stream

  def self.read(io:, length:, buffer:)
    io.read(length, buffer)
  rescue IOError, EOFError, SystemCallError
    raise Upload::InterruptedTransfer
  end
  private_class_method :read

  def self.record(upload:, file:, name:, part:, sha256:, content_type:)
    Upload.transaction do
      raise Upload::Conflict unless Upload.where(id: upload.id, state: Upload::RECEIVING).update_all(state: "receiving", updated_at: Time.current) == 1

      file ||= UploadFile.new(upload: upload, name: name, byte_size: part.total, content_type: content_type)
      file.update!(received_bytes: part.offset + part.length, sha256: sha256)
      file
    end
  end
  private_class_method :record
end
