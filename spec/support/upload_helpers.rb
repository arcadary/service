require_relative "mcp_helpers"

module UploadHelpers
  include McpHelpers

  def content_digest(bytes)
    "sha-256=:#{Base64.strict_encode64(Digest::SHA256.digest(bytes))}:"
  end

  def receive_file(upload:, name:, bytes:, content_type:, range: nil)
    body = range ? bytes[range] : bytes
    UploadService.receive(upload_id: upload.public_id, name: name, io: StringIO.new(body), content_type: content_type,
      content_length: body.bytesize, digest: content_digest(body), content_range: range && "bytes #{range.begin}-#{range.end}/#{bytes.bytesize}")
  end

  def confirmed_upload(kind:, files:, uploader: admin_username)
    upload = UploadService.create(kind: kind, uploader: uploader)
    files.each { |name, (bytes, content_type)| receive_file(upload: upload, name: name, bytes: bytes, content_type: content_type) }
    UploadService.confirm(upload_id: upload.public_id, uploader: uploader)
    UploadCheckJob.perform_now(upload.id)
    upload.reload
  end

  def put_upload_file(path, bytes:, content_type:, authorization: admin_authorization, digest: content_digest(bytes), headers: {})
    put path, params: bytes, headers: { "Authorization" => authorization, "CONTENT_TYPE" => content_type, "Content-Digest" => digest }.merge(headers)
  end
end
