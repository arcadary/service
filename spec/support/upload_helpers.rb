require_relative "mcp_helpers"

module UploadHelpers
  include McpHelpers

  def content_digest(bytes)
    "sha-256=:#{Base64.strict_encode64(Digest::SHA256.digest(bytes))}:"
  end

  def receive_file(upload:, name:, bytes:, content_type:)
    UploadService.receive(upload_id: upload.public_id, name: name, io: StringIO.new(bytes), content_type: content_type,
      content_length: bytes.bytesize, digest: content_digest(bytes))
  end

  def receive_part(upload:, name:, bytes:, range:, content_type:)
    part = bytes[range]
    UploadService.receive(upload_id: upload.public_id, name: name, io: StringIO.new(part), content_type: content_type,
      content_length: part.bytesize, digest: content_digest(part), content_range: "bytes #{range.begin}-#{range.end}/#{bytes.bytesize}")
  end

  def confirmed_upload(kind:, files:)
    upload = UploadService.create(kind: kind)
    files.each { |name, (bytes, content_type)| receive_file(upload: upload, name: name, bytes: bytes, content_type: content_type) }
    UploadService.confirm(upload_id: upload.public_id)
    UploadCheckJob.perform_now(upload.id)
    upload.reload
  end

  def put_upload_file(path, bytes:, content_type:, authorization: admin_authorization, digest: content_digest(bytes))
    put path, params: bytes, headers: { "Authorization" => authorization, "CONTENT_TYPE" => content_type, "Content-Digest" => digest }
  end

  def put_upload_part(path, bytes:, range:, content_type:, total: bytes.bytesize, body: bytes[range], digest: content_digest(bytes[range]))
    put path, params: body, headers: { "Authorization" => admin_authorization, "CONTENT_TYPE" => content_type, "Content-Digest" => digest,
      "Content-Range" => "bytes #{range.begin}-#{range.end}/#{total}" }
  end
end
