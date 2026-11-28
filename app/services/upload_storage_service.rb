class UploadStorageService
  def self.lock(upload:, name:)
    path = path(upload: upload, name: name)
    path.dirname.mkpath
    path.open(File::RDWR | File::CREAT, binmode: true) do |file|
      raise Upload::Conflict unless file.flock(File::LOCK_EX | File::LOCK_NB)

      yield file
    end
  rescue SystemCallError
    raise Upload::StorageUnavailable
  end

  def self.resume_at(file:, offset:)
    raise Upload::StorageUnavailable if file.size < offset

    file.truncate(offset)
    file.seek(offset)
  end

  def self.read(upload:, name:, range: nil)
    path = path(upload: upload, name: name)
    range ? path.open("rb") { |file| file.pread(range.size, range.begin) } : path.binread
  rescue SystemCallError, EOFError
    raise Upload::StorageUnavailable
  end

  def self.path(upload:, name:)
    raise Upload::Rejected unless UploadFile.valid_name?(name)

    StorageConfigurationService.uploads_root.join(upload.public_id, name)
  end

  def self.delete(public_id:)
    FileUtils.rm_rf(StorageConfigurationService.uploads_root.join(public_id))
  end

  def self.directories
    root = StorageConfigurationService.uploads_root
    root.exist? ? root.children.select(&:directory?).map { |child| child.basename.to_s } : []
  end
end
