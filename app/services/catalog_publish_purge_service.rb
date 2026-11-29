class CatalogPublishPurgeService
  class NotFound < StandardError; end

  RETENTION = 7.days

  def self.start(game_id:, files:, pictures:)
    return if files.empty? && pictures.empty?
    return if pictures.empty? && !Rails.application.config.x.cdn_purge

    receipt = SecureRandom.uuid
    batch = { game_id: game_id, files: files, pictures: pictures }
    enqueue(receipt: receipt, batch: batch)
    receipt
  end

  def self.status(game_id:, receipt:)
    find(game_id: game_id, receipt: receipt).fetch(:state)
  end

  def self.retry(game_id:, receipt:)
    record = find(game_id: game_id, receipt: receipt)
    enqueue(receipt: receipt, batch: record.except(:state)) if record[:state] == "failed"
  end

  def self.perform(receipt:, batch:)
    batch.fetch(:pictures).each { |key| ScreenshotService.purge(key: key, purge_cdn: false) }
    if Rails.application.config.x.cdn_purge
      batch.fetch(:files).each_slice(30) { |files| CdnService.purge(files: files) }
    end
    store(receipt: receipt, batch: batch, state: "complete")
  rescue CdnService::PurgeFailed, CdnService::PurgeRefused, CdnService::SecretsMissing, Picture::StorageUnavailable
    store(receipt: receipt, batch: batch, state: "failed")
    raise
  end

  def self.enqueue(receipt:, batch:)
    store(receipt: receipt, batch: batch, state: "pending")
    return if CatalogPublishPurgeJob.perform_later(receipt: receipt, batch: batch)

    store(receipt: receipt, batch: batch, state: "failed")
  rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError
    store(receipt: receipt, batch: batch, state: "failed")
  end
  private_class_method :enqueue

  def self.find(game_id:, receipt:)
    raise NotFound unless /\A[0-9a-f-]{36}\z/.match?(receipt)

    record = Rails.cache.read("catalog-purge/#{receipt}")
    raise NotFound unless record && record[:game_id] == game_id

    record
  end
  private_class_method :find

  def self.store(receipt:, batch:, state:)
    Rails.cache.write("catalog-purge/#{receipt}", batch.merge(state: state), expires_in: RETENTION)
  end
  private_class_method :store
end
