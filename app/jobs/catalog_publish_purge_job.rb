class CatalogPublishPurgeJob < ApplicationJob
  self.log_arguments = false

  retry_on CdnService::PurgeFailed, wait: :polynomially_longer, attempts: 12
  retry_on Picture::StorageUnavailable, wait: 1.hour, attempts: :unlimited

  def perform(receipt:, batch:)
    CatalogPublishPurgeService.perform(receipt: receipt, batch: batch)
  end
end
