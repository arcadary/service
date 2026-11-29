class ReleaseAlternateService
  def self.add(reason:, idempotency_key:, release_id:, medium:, sha1:, size: nil, format: nil)
    CatalogAuthoringService.call(operation: "add_alternate_sha1", expected_revisions: {}, reason: reason, idempotency_key: idempotency_key,
      attributes: { release_id: release_id, medium: medium, sha1: sha1, size: size, format: format }.compact)
    release_id
  end

  def self.remove(reason:, idempotency_key:, release_id:, sha1:)
    CatalogAuthoringService.call(operation: "remove_alternate_sha1", expected_revisions: {}, reason: reason, idempotency_key: idempotency_key,
      attributes: { release_id: release_id, sha1: sha1 })
    release_id
  end
end
