class StorageConfigurationService
  R2_KEYS = %w[R2_PUBLIC_BUCKET R2_ENDPOINT R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY].freeze

  def self.require_storage!
    raise Upload::StorageDisabled unless (local_root || r2_configured?) && media_base_url.present?
  end

  def self.media_base_url
    Rails.application.config.x.media_base_url
  end

  def self.media_url(key:)
    "#{media_base_url}/#{key}"
  end

  def self.media_service
    require_storage!
    local_root ? MediaStorageService::Disk.new(root: local_root) : MediaStorageService::Bucket.new
  end

  def self.uploads_root
    Pathname(Rails.application.config.x.uploads_root)
  end

  def self.local_root
    Rails.application.config.x.local_media_root.presence
  end
  private_class_method :local_root

  def self.r2_configured?
    R2_KEYS.all? { |name| ENV[name].present? }
  end
  private_class_method :r2_configured?
end
