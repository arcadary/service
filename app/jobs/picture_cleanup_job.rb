class PictureCleanupJob < ApplicationJob
  retry_on Picture::StorageUnavailable, wait: 1.hour, attempts: :unlimited

  def perform(key)
    ScreenshotService.purge(key: key)
  end
end
