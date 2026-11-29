require "aws-sdk-s3"

module MediaStorageService
  class Disk
    def initialize(root:)
      @root = root
    end

    def upload(key, io, content_type:)
      path = @root.join(key)
      path.dirname.mkpath
      path.open("wb") { |file| IO.copy_stream(io, file) }
    end

    def delete(key)
      FileUtils.rm_f(@root.join(key))
    end

    def delete_prefixed(prefix)
      FileUtils.rm_rf(@root.join(prefix))
    end

    def exist?(key)
      @root.join(key).file?
    end
  end

  class Bucket
    CACHE_CONTROL = "public, max-age=3600, s-maxage=31536000"

    def initialize
      @name = ENV.fetch("R2_PUBLIC_BUCKET")
      @client = Aws::S3::Client.new(region: "auto", endpoint: ENV.fetch("R2_ENDPOINT"),
        access_key_id: ENV.fetch("R2_ACCESS_KEY_ID"), secret_access_key: ENV.fetch("R2_SECRET_ACCESS_KEY"),
        request_checksum_calculation: "when_required", response_checksum_validation: "when_required")
    end

    def upload(key, io, content_type:)
      @client.put_object(bucket: @name, key: key, body: io, content_type: content_type, cache_control: CACHE_CONTROL)
    end

    def delete(key)
      @client.delete_object(bucket: @name, key: key)
    end

    def delete_prefixed(prefix)
      @client.list_objects_v2(bucket: @name, prefix: prefix).each_page do |page|
        objects = page.contents.map { |object| { key: object.key } }
        next if objects.empty?

        result = @client.delete_objects(bucket: @name, delete: { objects: objects })
        raise Upload::StorageUnavailable if result.errors.any?
      end
    end
  end
end
